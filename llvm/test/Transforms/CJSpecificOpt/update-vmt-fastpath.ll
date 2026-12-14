; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefixes=IR,IR-X64
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each %s | llc -mtriple=x86_64-unknown-linux-gnu -O2 -o - | FileCheck %s --check-prefix=ASM-X64
; RUN: opt --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -passes='default<O2>' -verify-each %s | llc -mtriple=aarch64-unknown-linux-gnu -O2 -o - | FileCheck %s --check-prefix=ASM-A64
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<Os>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -passes='default<O0>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -cangjie-lto -mtriple=x86_64-unknown-linux-gnu -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -mtriple=arm-unknown-linux-gnueabi -data-layout=e-p:32:32 -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP
; RUN: opt --cangjie-pipeline -mtriple=wasm32-unknown-unknown -data-layout=e-m:e-p:32:32-p10:8:8-p20:8:8-i64:64-n32:64-S128 -passes='default<O2>' -verify-each -S %s | FileCheck %s --check-prefix=SKIP

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
%ExtensionDef = type { i32, i8, i8, i16, ptr, ptr, ptr, ptr }

@A.ti = internal global %TypeInfo { ptr null, i8 -128, i8 0, i16 0, i32 0, ptr null, i32 0, i8 1, i8 0, i16 1, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null } #0
@B.ti = internal global %TypeInfo { ptr null, i8 -128, i8 0, i16 0, i32 0, ptr null, i32 0, i8 1, i8 0, i16 1, ptr null, ptr null, ptr null, ptr null, ptr @A.ti, ptr @table, ptr null, ptr null } #0
@table = internal global [1 x ptr] [ptr @B_ed_A]
@B_ed_A = internal global %ExtensionDef { i32 0, i8 1, i8 -128, i16 1, ptr @B.ti, ptr @A.ti, ptr null, ptr @methods }
@methods = internal global [1 x ptr] [ptr @impl_B]

declare void @CJ_MCC_UpdateVMT(ptr, ptr, ptr) #1
declare ptr @llvm.cj.get.vtable.func(ptr, i64, i64, ptr)
declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @sink(ptr) #1

define internal i64 @impl_B(ptr addrspace(1) %this) gc "cangjie" {
  ret i64 42
}

; Dynamic UpdateVMT gets acquire i8 flag check at offset 5 with cold slow call.
; IR-LABEL: define void @dynamic_update(
; IR: %vmt.flag.ptr = getelementptr inbounds i8, ptr %ext, i64 5
; IR-NEXT: %vmt.flag = load atomic i8, ptr %vmt.flag.ptr acquire, align 1
; IR-NEXT: %vmt.flag.bits = and i8 %vmt.flag, 6
; IR-NEXT: %vmt.need.update = icmp ne i8 %vmt.flag.bits, 6
; IR-NEXT: br i1 %vmt.need.update, label %vmt.slow, label %vmt.cont, !prof [[VMT_PROF:![0-9]+]]
; IR: vmt.slow:
; IR-NEXT: {{(tail )?}}call void @CJ_MCC_UpdateVMT(ptr %ti, ptr %itf, ptr %ext) #[[COLD_ATTR:[0-9]+]]
; IR-NEXT: br label %vmt.cont
; IR: vmt.cont:
; IR-NEXT: ret void
;
; ASM-X64-LABEL: dynamic_update:
; ASM-X64: movzbl 5(%rdx), %eax
; ASM-X64: notb %al
; ASM-X64: testb $6, %al
; ASM-X64: jne
; ASM-X64: callq CJ_MCC_UpdateVMT
;
; ASM-A64-LABEL: dynamic_update:
; ASM-A64: add {{x[0-9]+}}, x2, #5
; ASM-A64: ldarb
; ASM-A64: mvn
; ASM-A64: tst {{w[0-9]+}}, #0x6
; ASM-A64: b.ne
; ASM-A64: bl CJ_MCC_UpdateVMT
;
; SKIP-LABEL: define void @dynamic_update(
; SKIP-NOT: load atomic i8
; SKIP: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr %itf, ptr %ext)
define void @dynamic_update(ptr %ti, ptr %itf, ptr %ext) gc "cangjie" {
  call void @CJ_MCC_UpdateVMT(ptr %ti, ptr %itf, ptr %ext)
  ret void
}

; Per-function optsize skips inline expansion even under -O2.
; IR-LABEL: define void @dynamic_update_optsize(
; IR-NOT: load atomic i8
; IR: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr %itf, ptr %ext)
define void @dynamic_update_optsize(ptr %ti, ptr %itf, ptr %ext) optsize gc "cangjie" {
  call void @CJ_MCC_UpdateVMT(ptr %ti, ptr %itf, ptr %ext)
  ret void
}

; Per-function minsize skips inline expansion even under -O2.
; IR-LABEL: define void @dynamic_update_minsize(
; IR-NOT: load atomic i8
; IR: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr %itf, ptr %ext)
define void @dynamic_update_minsize(ptr %ti, ptr %itf, ptr %ext) minsize gc "cangjie" {
  call void @CJ_MCC_UpdateVMT(ptr %ti, ptr %itf, ptr %ext)
  ret void
}

; Operand bundles on the slow call are preserved intact.
; IR-LABEL: define void @update_with_bundle(
; IR: %vmt.flag = load atomic i8, ptr %vmt.flag.ptr acquire, align 1
; IR: vmt.slow:
; IR-NEXT: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr %itf, ptr %ext) #[[COLD_ATTR]] [ "deopt"(i32 7) ]
define void @update_with_bundle(ptr %ti, ptr %itf, ptr %ext) gc "cangjie" {
  call void @CJ_MCC_UpdateVMT(ptr %ti, ptr %itf, ptr %ext) [ "deopt"(i32 7) ]
  ret void
}

; CJDevirtualOpt still hoists loop-invariant UpdateVMT to preheader BEFORE
; CJSpecificOpt expands the hoisted call (leaving the loop body clean).
; IR-LABEL: define void @loop_hoisted_update(
; IR: pre:
; IR: load atomic i8, ptr %vmt.flag.ptr acquire, align 1
; IR: vmt.slow:
; IR: call void @CJ_MCC_UpdateVMT(ptr %ti, ptr {{(nonnull )?}}@A.ti, ptr %ext) #[[COLD_ATTR]]
; IR: loop:
; IR-NOT: load atomic i8
; IR-NOT: @CJ_MCC_UpdateVMT
; IR: exit:
define void @loop_hoisted_update(ptr %ti, ptr %ext, i1 %enter, i64 %n) gc "cangjie" {
entry:
  br i1 %enter, label %pre, label %exit
pre:
  call void @sink(ptr %ext)
  br label %loop
loop:
  %i = phi i64 [ 0, %pre ], [ %next, %loop ]
  notail call void @CJ_MCC_UpdateVMT(ptr %ti, ptr @A.ti, ptr %ext)
  call void @sink(ptr %ti)
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; CJDevirtualOpt still devirtualizes constant virtual dispatch cleanly.
; IR-LABEL: define i64 @devirt_still_works(
; IR-NOT: call i64 %
; IR: ret i64 42
define i64 @devirt_still_works() gc "cangjie" {
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @B.ti, i32 8)
  %ti = load ptr, ptr addrspace(1) %obj, align 8
  %fn = call ptr @llvm.cj.get.vtable.func(ptr %ti, i64 0, i64 0, ptr @A.ti), !IntroType !0, !objType !1
  %res = call i64 %fn(ptr addrspace(1) %obj)
  ret i64 %res
}

; IR-X64-DAG: attributes #[[COLD_ATTR]] = { cold }
; IR-X64-DAG: [[VMT_PROF]] = !{!"branch_weights", i32 1, i32 1000}

attributes #0 = { "CFileKlass" }
attributes #1 = { nounwind "cj-runtime" "gc-leaf-function" }
!0 = !{!"A"}
!1 = !{!"A.ti"}

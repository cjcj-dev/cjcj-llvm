; RUN: llc --cangjie-pipeline -enable-gc-fast-path=false -print-module-scope -print-after=cj-barrier-lowering -filter-print-funcs=probe -o /dev/null %s 2> %t.dump
; RUN: sed '1d' %t.dump > %t.ll
; RUN: FileCheck %s --check-prefix=LOWER < %t.ll
; RUN: opt -passes='function(early-cse<memssa>,gvn,loop-mssa(licm)),verify' -S %t.ll | FileCheck %s --check-prefix=OPT
; RUN: llc --cangjie-pipeline -enable-gc-fast-path=false -verify-machineinstrs -o - %s | FileCheck %s --check-prefix=ASM
target triple = "x86_64-unknown-linux-gnu"

; The two first stores are in the same call-free interval. The following
; stores use the identical address but must observe each new carrier/mask.
; LOWER-LABEL: define {{.*}}@probe(
; LOWER: loop:
; LOWER: [[DATA:%[^ ]+]] = call i8* asm
; LOWER: [[MASK:%[^ ]+]] = load i64
; LOWER: store atomic i64 [[MASK]], {{.*}} unordered
; LOWER-NOT: call i8* asm
; LOWER-NOT: = load i64
; LOWER: store atomic i64 [[MASK]], {{.*}} unordered
; OPT-LABEL: define {{.*}}@probe(
; OPT: call i8* asm
; OPT: call void @ordinary()
; OPT: call i8* asm
; OPT: [[NEXT:%[^ ]+]] = load i64
; OPT: store atomic i64 [[NEXT]], {{.*}} unordered
; OPT: call token (...) @llvm.cj.gc.statepoint
; OPT: call i8* asm
; OPT: [[AFTER:%[^ ]+]] = load i64
; OPT: store atomic i64 [[AFTER]], {{.*}} unordered
; ASM-LABEL: probe:
; ASM: movq 96(%r15),
; ASM: callq ordinary
; ASM: movq 96(%r15),
; ASM: callq safepoint
; ASM: movq 96(%r15),
define i8 addrspace(1)* @probe(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %next, %loop ]
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* null, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 1), !cj.barrier.elided !0
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* null, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 1), !cj.barrier.elided !0
  call void @ordinary()
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* null, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 1), !cj.barrier.elided !0
  %sp = call token (...) @llvm.cj.gc.statepoint(i64 1, i32 0, void ()* @safepoint, i32 0, i32 0)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* null, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i32 1), !cj.barrier.elided !0
  %next = add i32 %i, 1
  %more = icmp ult i32 %next, %n
  br i1 %more, label %loop, label %exit
exit:
  %p = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  ret i8 addrspace(1)* %p
}
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare token @llvm.cj.gc.statepoint(...)
declare void @ordinary()
declare void @safepoint()
!0 = !{}

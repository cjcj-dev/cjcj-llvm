; RUN: llc -cj-barrier-domain-reuse=false --cangjie-pipeline -print-module-scope -print-after=cj-barrier-lowering -filter-print-funcs=unwind_interval -o /dev/null %s 2> %t.dump
; RUN: sed '1d' %t.dump > %t.ll
; RUN: opt -passes='function(early-cse<memssa>,gvn,loop-mssa(licm)),verify' -S %t.ll -o %t.opt.ll
; RUN: FileCheck %s --check-prefix=IR < %t.opt.ll
; RUN: llc -cj-barrier-domain-reuse=false --cangjie-pipeline -verify-machineinstrs %t.opt.ll -o - | FileCheck %s --check-prefix=ASM
target triple = "x86_64-unknown-linux-gnu"

; No stores in the loop. Give the fixture's slow read stub leaf/readonly
; effects too, so an incidental MemoryDef cannot stand in for the managed call.
declare i8 addrspace(1)* @CJ_MCC_LoadBarrierOnOopFieldPreloaded(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*) readonly "gc-leaf-function"
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @pure() readnone
declare void @ro() readonly
declare i1 @leaf(i8 addrspace(1)*) readonly "gc-leaf-function"
declare i64 @strlen(i8*) readonly "cj2c" "gc-leaf-function"
declare i32 @personality(...)
declare void @observe(i8 addrspace(1)*, i8 addrspace(1)*) "gc-leaf-function"

; IR-LABEL: define {{.*}}@epochs(
; IR: loop:
; IR: call i8* asm
; IR: call void @pure()
; IR: call i8* asm
; IR: call void @ro()
; IR: call i8* asm
; IR: br i1
; ASM-LABEL: epochs:
; ASM: movq 96(%r15)
; ASM: callq pure
; ASM: movq 96(%r15)
; ASM: callq ro
; ASM: movq 96(%r15)
define i1 @epochs(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot, i1 %again) gc "cangjie" {
entry:
  br label %loop
loop:
  %a = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  call void @pure() readnone
  %b = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  call void @ro() readonly
  %c = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  %ab = icmp eq i8 addrspace(1)* %a, %b
  %bc = icmp eq i8 addrspace(1)* %b, %c
  %same = and i1 %ab, %bc
  br i1 %again, label %loop, label %out
out:
  ret i1 %same
}

; A leaf permits CSE of the carrier; both reference values still have users.
; IR-LABEL: define {{.*}}@leaf_interval(
; IR: call i8* asm
; IR: call i1 @leaf(
; IR-NOT: call i8* asm
; IR: ret i1
define i1 @leaf_interval(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  %a = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  %v = call i1 @leaf(i8 addrspace(1)* %a)
  %b = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  %ok = icmp eq i8 addrspace(1)* %a, %b
  %r = xor i1 %ok, %v
  ret i1 %r
}

; Raw codegen IR can still carry the native call before statepoint rewriting.
; Its transition invalidates cached GC data even with an explicit leaf tag.
; IR-LABEL: define {{.*}}@native_interval(
; IR: call i8* asm
; IR: call i64 @strlen({{.*}}[ "cj.gc-state"() ]
; IR: call i8* asm
; IR: ret i1
define i1 @native_interval(i8* %str, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  %a = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  %len = call i64 @strlen(i8* %str)
  %b = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  %same = icmp eq i8 addrspace(1)* %a, %b
  %empty = icmp eq i64 %len, 0
  %r = xor i1 %same, %empty
  ret i1 %r
}

; IR-LABEL: define {{.*}}@unwind_interval(
; IR: call i8* asm
; IR: invoke void %target()
; IR: normal:
; IR: call i8* asm
; IR: unwind:
; IR: landingpad
; IR: call i8* asm
; ASM-LABEL: unwind_interval:
; ASM: movq 96(%r15)
; ASM: callq *
; ASM: movq 96(%r15)
; ASM: movq 96(%r15)
define i8 addrspace(1)* @unwind_interval(void ()* %target, i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" personality i32 (...)* @personality {
  %a = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  invoke void %target() readonly to label %normal unwind label %unwind
normal:
  %b = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  ret i8 addrspace(1)* %b
unwind:
  %ex = landingpad {i8*, i32} cleanup
  %c = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %base, i8 addrspace(1)* addrspace(1)* %slot), !cj.heap.slot !0
  call void @observe(i8 addrspace(1)* %a, i8 addrspace(1)* %c)
  resume {i8*, i32} %ex
}
!0 = !{}

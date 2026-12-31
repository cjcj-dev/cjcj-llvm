; RUN: llc -cangjie-stack-check-size=0 -O2 -verify-machineinstrs < %s | FileCheck %s
; RUN: llc -cangjie-stack-check-size=0 -O2 -verify-machineinstrs < %s | llvm-mc -triple=x86_64-unknown-linux-gnu -filetype=obj -o /dev/null

; With an 8-byte stack alignment the frame has no padding. Only RBP and RBX are
; saved, so there is nothing to release before calling the grow stub, but SP
; still has to be aligned down by 8 bytes.
; CHECK-LABEL: csr_only:
; CHECK:       pushq %rbp
; CHECK:       pushq %rbx
; CHECK-NOT:   subq
; CHECK:       jbe [[OVERFLOW:.Lstack.overflow[0-9]+]]
; CHECK-NEXT:  [[RESUME:.Lstack.check.end[0-9]+]]:
; CHECK:       [[OVERFLOW]]:
; CHECK-NEXT:  addq $-8, %rsp
; CHECK-NEXT:  movabsq $32, %rax
; CHECK-NEXT:  callq CJ_MCC_StackGrowStub
; CHECK:       subq $-8, %rsp
; CHECK-NEXT:  jmp [[RESUME]]

target triple = "x86_64-unknown-linux-gnu"
declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)

define void @csr_only() "frame-pointer"="all" gc "cangjie" {
  %token = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  call void asm sideeffect "", "~{rbx}"()
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"override-stack-alignment", i32 8}

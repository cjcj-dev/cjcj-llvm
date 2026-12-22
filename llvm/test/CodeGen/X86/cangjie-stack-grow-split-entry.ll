; RUN: llc -O2 -verify-machineinstrs < %s | FileCheck %s
; Lowering the select can split the entry block before the stack check.
; Check the default-enabled grow path and the incoming XMM argument across it.
; CHECK-LABEL: split:
; CHECK-NOT:   .LBB
; CHECK:       jbe [[OVERFLOW:.Lstack.overflow[0-9]+]]
; CHECK-NEXT:  [[RESUME:.Lstack.check.end[0-9]+]]:
; CHECK:       [[OVERFLOW]]:
; CHECK:       callq CJ_MCC_StackGrowStub
; CHECK:       jmp [[RESUME]]

target triple = "x86_64-unknown-linux-gnu"
declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare i1 @llvm.is.fpclass.f64(double, i32 immarg)

define double @split(double %x, ptr %unused) gc "cangjie" {
entry:
  %token = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %bad = call i1 @llvm.is.fpclass.f64(double %x, i32 543)
  %gt = fcmp ogt double %x, 1.0
  %cond = or i1 %bad, %gt
  %v = select i1 %cond, double 1.0, double %x
  call void asm sideeffect "", "~{rbx}"()
  ret double %v
}

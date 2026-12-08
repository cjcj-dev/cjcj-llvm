; RUN: llc -O2 --cangjie-pipeline -mtriple=armv7-linux-gnueabihf < %s | FileCheck %s

; Regression test: ARM32 prologue must record frame size via preCJStackCheck so
; a large-frame leaf function does not have its StackCheck elided as FrameSize=0.

declare void @CJ_MCC_StackCheck()
declare token @llvm.cj.gc.statepoint(...)

define i8 @arm_large_leaf_stack_check() gc "cangjie" {
; CHECK-LABEL: arm_large_leaf_stack_check:
; CHECK:       bl CJ_MCC_StackGrowStub
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 5, i32 0, void ()* @CJ_MCC_StackCheck, i32 0, i32 0)
  %buf = alloca [2048 x i8], align 4
  %p = getelementptr inbounds [2048 x i8], [2048 x i8]* %buf, i32 0, i32 0
  store volatile i8 42, i8* %p, align 1
  %v = load volatile i8, i8* %p, align 1
  ret i8 %v
}

define i32 @arm_large_leaf_live_r0(i32 %arg) gc "cangjie" {
; CHECK-LABEL: arm_large_leaf_live_r0:
; CHECK:       bl CJ_MCC_StackGrowStub
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 5, i32 0, void ()* @CJ_MCC_StackCheck, i32 0, i32 0)
  %buf = alloca [2048 x i8], align 4
  %p = getelementptr inbounds [2048 x i8], [2048 x i8]* %buf, i32 0, i32 0
  %b = trunc i32 %arg to i8
  store volatile i8 %b, i8* %p, align 1
  %v = load volatile i8, i8* %p, align 1
  %z = zext i8 %v to i32
  %sum = add i32 %arg, %z
  ret i32 %sum
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"HasRewrittenStatepoint", i32 1}

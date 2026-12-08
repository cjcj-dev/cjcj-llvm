; RUN: llc -O2 --cangjie-pipeline -mtriple=armv7-linux-gnueabihf < %s | FileCheck %s
; RUN: llc -O2 --cangjie-pipeline -mtriple=armv7-linux-gnueabihf -frame-pointer=all < %s | FileCheck %s --check-prefix=FP
; RUN: llc -O2 --cangjie-pipeline -mtriple=thumbv7-linux-gnueabihf < %s | FileCheck %s --check-prefix=THUMB

; Regression test: ARM32/Thumb2 prologue must record frame size via preCJStackCheck so
; a large-frame leaf function does not have its StackCheck elided as FrameSize=0,
; and must pass FrameSize via an 8-byte-aligned stack slot (immune to PLT clobber of r12)
; after FP setup (r11) and before SP frame subtraction.

declare void @CJ_MCC_StackCheck()
declare token @llvm.cj.gc.statepoint(...)

define i8 @arm_large_leaf_stack_check() gc "cangjie" {
; CHECK-LABEL: arm_large_leaf_stack_check:
; CHECK:       movw r12, #2064
; CHECK-NEXT:  sub sp, sp, #8
; CHECK-NEXT:  str r12, [sp]
; CHECK-NEXT:  bl CJ_MCC_StackGrowStub
; CHECK:       add sp, sp, #8
; CHECK:       sub sp, sp, #2048
; FP-LABEL:    arm_large_leaf_stack_check:
; FP:          add r11, sp, #4
; FP-NEXT:     movw r12, #2064
; FP-NEXT:     sub sp, sp, #8
; FP-NEXT:     str r12, [sp]
; FP-NEXT:     bl CJ_MCC_StackGrowStub
; FP:          add sp, sp, #8
; FP:          sub sp, sp, #2048
; THUMB-LABEL: arm_large_leaf_stack_check:
; THUMB:       push {lr}
; THUMB:       movw r12, #2064
; THUMB-NEXT:  sub.w sp, sp, #8
; THUMB-NEXT:  str.w r12, [sp]
; THUMB-NEXT:  bl CJ_MCC_StackGrowStub
; THUMB:       add.w sp, sp, #8
; THUMB:       subw sp, sp, #2052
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
; CHECK:       movw r12, #16416
; CHECK-NEXT:  sub sp, sp, #8
; CHECK-NEXT:  str r12, [sp]
; CHECK-NEXT:  bl CJ_MCC_StackGrowStub
; CHECK:       add sp, sp, #8
; CHECK:       sub sp, sp, #16384
; FP-LABEL:    arm_large_leaf_live_r0:
; FP:          add r11, sp, #12
; FP-NEXT:     movw r12, #16416
; FP-NEXT:     sub sp, sp, #8
; FP-NEXT:     str r12, [sp]
; FP-NEXT:     bl CJ_MCC_StackGrowStub
; FP:          add sp, sp, #8
; FP:          sub sp, sp, #16384
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 5, i32 0, void ()* @CJ_MCC_StackCheck, i32 0, i32 0)
  %buf = alloca [16384 x i8], align 4
  %p = getelementptr inbounds [16384 x i8], [16384 x i8]* %buf, i32 0, i32 0
  %b = trunc i32 %arg to i8
  store volatile i8 %b, i8* %p, align 1
  %v = load volatile i8, i8* %p, align 1
  %z = zext i8 %v to i32
  %sum = add i32 %arg, %z
  ret i32 %sum
}

define i8 @arm_huge_leaf_stack_check() gc "cangjie" {
; CHECK-LABEL: arm_huge_leaf_stack_check:
; CHECK:       movw r12, #
; CHECK-NEXT:  movt r12, #1
; CHECK-NEXT:  sub sp, sp, #8
; CHECK-NEXT:  str r12, [sp]
; CHECK-NEXT:  bl CJ_MCC_StackGrowStub
; CHECK:       add sp, sp, #8
; CHECK:       sub sp, sp, #65536
; FP-LABEL:    arm_huge_leaf_stack_check:
; FP:          add r11, sp, #
; FP-NEXT:     movw r12, #
; FP-NEXT:     movt r12, #1
; FP-NEXT:     sub sp, sp, #8
; FP-NEXT:     str r12, [sp]
; FP-NEXT:     bl CJ_MCC_StackGrowStub
; FP:          add sp, sp, #8
; FP:          sub sp, sp, #65536
; THUMB-LABEL: arm_huge_leaf_stack_check:
; THUMB:       push {lr}
; THUMB:       movw r12, #
; THUMB-NEXT:  movt r12, #1
; THUMB-NEXT:  sub.w sp, sp, #8
; THUMB-NEXT:  str.w r12, [sp]
; THUMB-NEXT:  bl CJ_MCC_StackGrowStub
; THUMB:       add.w sp, sp, #8
; THUMB:       sub.w sp, sp, #65536
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 5, i32 0, void ()* @CJ_MCC_StackCheck, i32 0, i32 0)
  %buf = alloca [65536 x i8], align 4
  %p = getelementptr inbounds [65536 x i8], [65536 x i8]* %buf, i32 0, i32 0
  store volatile i8 7, i8* %p, align 1
  %v = load volatile i8, i8* %p, align 1
  ret i8 %v
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"HasRewrittenStatepoint", i32 1}

; RUN: llc -O2 --cangjie-pipeline -mtriple=aarch64-linux-gnu < %s | FileCheck %s
; RUN: llc -O2 --cangjie-pipeline -mtriple=aarch64-linux-gnu -filetype=obj -o /dev/null < %s

; Regression test: AArch64 StackCheck overflow restore/revert for frames >= 16MiB
; must not emit invalid ADDXri/SUBXri with lsl #24.

declare void @CJ_MCC_StackCheck()
declare token @llvm.cj.gc.statepoint(...)
declare void @sink(i8*)

define void @large_frame_stack_check() gc "cangjie" {
; CHECK-LABEL: large_frame_stack_check:
; CHECK-NOT:   lsl #24
; CHECK:       mov x9, #16777216
; CHECK-NEXT:  add sp, sp, x9
; CHECK:       bl CJ_MCC_StackGrowStub
; CHECK:       mov x9, #16777216
; CHECK-NEXT:  sub sp, sp, x9
entry:
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 5, i32 0, void ()* @CJ_MCC_StackCheck, i32 0, i32 0)
  %buf = alloca [16777216 x i8], align 16
  %ptr = getelementptr inbounds [16777216 x i8], [16777216 x i8]* %buf, i64 0, i64 0
  call void @sink(i8* %ptr)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"HasRewrittenStatepoint", i32 1}

; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 %s -o - | FileCheck %s
; RUN: llc -mtriple=arm64-apple-darwin -O2 %s -o - | FileCheck %s

; Repeated argument setup makes each pair profitable to outline. Keep the
; statepoint in its GC frame and the N2C call in the wrapper that owns it.
; CHECK-NOT: OUTLINED_FUNCTION_
; CHECK: bl {{_?}}managed
; CHECK-NOT: OUTLINED_FUNCTION_
; CHECK: bl {{_?}}managed
; CHECK-NOT: OUTLINED_FUNCTION_
; CHECK: bl {{_?}}CJ_MCC_N2CStub
; CHECK-NOT: OUTLINED_FUNCTION_
; CHECK: bl {{_?}}CJ_MCC_N2CStub
; CHECK-NOT: OUTLINED_FUNCTION_

declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare void @managed(i64, i64, i64, i64, i64, i64, i64, i64)
declare void @CJ_MCC_N2CStub(...)
@body.CJStubGV = internal global ptr @body
declare void @body(i64, i64, i64, i64, i64, i64, i64, i64) "c2cj" "cfunc" gc "cangjie"

define void @gc0() minsize gc "cangjie" {
  %t = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(
      i64 0, i32 0, ptr elementtype(void (i64, i64, i64, i64, i64, i64, i64, i64)) @managed,
      i32 8, i32 0, i64 1, i64 2, i64 3, i64 4, i64 5, i64 6, i64 7, i64 8)
  ret void
}

define void @gc1() minsize gc "cangjie" {
  %t = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(
      i64 0, i32 0, ptr elementtype(void (i64, i64, i64, i64, i64, i64, i64, i64)) @managed,
      i32 8, i32 0, i64 1, i64 2, i64 3, i64 4, i64 5, i64 6, i64 7, i64 8)
  ret void
}

define void @stub0() minsize "cjstub" "cfunc" {
  call void @body(i64 10, i64 11, i64 12, i64 13, i64 14, i64 15, i64 16, i64 17)
  ret void
}

define void @stub1() minsize "cjstub" "cfunc" {
  call void @body(i64 10, i64 11, i64 12, i64 13, i64 14, i64 15, i64 16, i64 17)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O0 < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-apple-darwin -O0 < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-apple-darwin -O2 < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-w64-windows-gnu -O0 < %s | FileCheck %s
; RUN: llc -mtriple=aarch64-w64-windows-gnu -O2 < %s | FileCheck %s

; A C-ABI wrapper is not a Cangjie GC function: it has the "cjstub" attribute
; and no gc. Its call to the "c2cj" body must still go through CJ_MCC_N2CStub,
; which takes the thread out of the saferegion.

@managed.CJStubGV = internal global ptr @managed

declare void @CJ_MCC_N2CStub(...)
declare i64 @plain(i64)

define internal i64 @managed(i64 %x) noinline "c2cj" "cfunc" gc "cangjie" {
  %r = add i64 %x, 1
  ret i64 %r
}

define i64 @wrapper(i64 %x) "cfunc" "cjstub" {
; CHECK-LABEL: {{^_?}}wrapper:
; CHECK-NOT: bl{{q?[[:space:]]+_?}}managed
; CHECK: bl{{q?[[:space:]]+_?}}CJ_MCC_N2CStub
; CHECK-NOT: bl{{q?[[:space:]]+_?}}managed
; CHECK: ret
  %r = call i64 @managed(i64 %x)
  %s = add i64 %r, 1
  ret i64 %s
}

; At -O2 the call becomes a tail call, which must not reach the body directly.
define i64 @wrapper_tail(i64 %x) "cfunc" "cjstub" {
; CHECK-LABEL: {{^_?}}wrapper_tail:
; CHECK-NOT: {{[[:space:]]bl?[[:space:]]+_?}}managed{{[[:space:]]}}
; CHECK: {{[[:space:]]bl?[[:space:]]+_?}}CJ_MCC_N2CStub
; CHECK-NOT: {{[[:space:]]bl?[[:space:]]+_?}}managed{{[[:space:]]}}
  %r = tail call i64 @managed(i64 %x)
  ret i64 %r
}

; Calls to ordinary functions, and calls from ordinary functions, are unchanged.
define i64 @wrapper_plain(i64 %x) "cfunc" "cjstub" {
; CHECK-LABEL: {{^_?}}wrapper_plain:
; CHECK-NOT: CJ_MCC_N2CStub
; CHECK: bl{{q?[[:space:]]+_?}}plain
; CHECK: ret
  %r = call i64 @plain(i64 %x)
  %s = add i64 %r, 1
  ret i64 %s
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}

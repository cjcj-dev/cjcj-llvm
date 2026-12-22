; RUN: llc -mtriple=aarch64-linux-gnu -O0 -global-isel-abort=2 < %s 2>&1 | FileCheck %s --implicit-check-not=warning:
; RUN: llc -mtriple=aarch64-linux-gnu -O2 < %s | FileCheck %s

; The stub call needs the size of the callee's stack arguments, which call
; lowering records on the callee. GlobalISel must record it for tail calls too.
; The tail call is the only call to @managed, so no other call records it.

@managed.CJStubGV = internal global ptr @managed

declare void @CJ_MCC_N2CStub(...)

define internal i64 @managed(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i64 %i) noinline "c2cj" "cfunc" gc "cangjie" {
  ret i64 %i
}

; CHECK-LABEL: wrapper:
; CHECK:         mov x10, #16
; CHECK-NEXT:    stp x9, x10, [sp, #-16]!
; CHECK-NEXT:    b CJ_MCC_N2CStub
define i64 @wrapper(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i64 %i) "cfunc" "cjstub" {
  %r = tail call i64 @managed(i64 %a, i64 %b, i64 %c, i64 %d, i64 %e, i64 %f, i64 %g, i64 %h, i64 %i)
  ret i64 %r
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}

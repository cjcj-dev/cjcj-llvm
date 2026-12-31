; RUN: llc -mtriple=aarch64-unknown-linux-gnu < %s | FileCheck %s --check-prefix=FFI
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -filetype=obj < %s -o /dev/null
; RUN: llc -mtriple=aarch64-pc-windows-msvc < %s | FileCheck %s --check-prefix=WIN
; RUN: llc -mtriple=aarch64-pc-windows-msvc -filetype=obj < %s -o /dev/null

; 1. AArch64 FFI argument areas >= 65536 bytes materialize CallFrameSize in X10
;    with MOVZ + MOVK rather than truncating in a single unshifted MOVZ.
; 2. Windows AArch64 CallingConv::CangjieGC aligns its caller preserved mask
;    with CSR_Win_AArch64_AAPCS_SaveList so callers do not assume X0 survives
;    a call whose callee does not save X0.

@managed_big.CJStubGV = internal global ptr @managed_big
declare void @CJ_MCC_N2CStub(...)
declare cangjiegccc void @gc_helper()

define internal i64 @managed_big(ptr byval([65552 x i8]) %big) noinline "c2cj" "cfunc" gc "cangjie" {
  ret i64 0
}

; FFI-LABEL: wrapper_big:
; FFI:       mov x10, #16
; FFI-NEXT:  movk x10, #1, lsl #16
; FFI-NEXT:  stp x9, x10, [sp, #-16]!
; FFI-NEXT:  bl CJ_MCC_N2CStub
define i64 @wrapper_big(ptr %p) "cfunc" "cjstub" {
  %r = call i64 @managed_big(ptr byval([65552 x i8]) %p)
  ret i64 %r
}

; WIN-LABEL: win_caller:
; WIN:       mov [[SAVED:x1[9]|x2[0-8]]], x0
; WIN:       bl gc_helper
; WIN:       mov x0, [[SAVED]]
define i64 @win_caller(i64 %x) {
  call cangjiegccc void @gc_helper()
  ret i64 %x
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}

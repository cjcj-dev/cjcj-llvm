; RUN: sed 's/SIZE/4294967280/' %s | llc -mtriple=aarch64-unknown-linux-gnu | FileCheck %s
; RUN: sed 's/SIZE/4294967296/' %s | not --crash llc -mtriple=aarch64-unknown-linux-gnu -o /dev/null 2>&1 | FileCheck %s --check-prefix=LARGE

; The argument area size passed to the stub must not be truncated to 32 bits.
; LARGE: LLVM ERROR: CallFrameSizeForCJFFI is too large

@managed.CJStubGV = internal global ptr @managed
declare void @CJ_MCC_N2CStub(...)
declare !CallFrameSizeForCJFFI !1 i64 @managed(i64) "c2cj" "cfunc"

; CHECK-LABEL: wrapper:
; CHECK:       mov x10, #65520
; CHECK-NEXT:  movk x10, #65535, lsl #16
; CHECK-NEXT:  stp x9, x10, [sp, #-16]!
; CHECK-NEXT:  bl CJ_MCC_N2CStub
define i64 @wrapper(i64 %x) "cfunc" "cjstub" {
  %r = call i64 @managed(i64 %x)
  %s = add i64 %r, 1
  ret i64 %s
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}
!1 = !{i64 SIZE}

; RUN: sed 's/SIZE/2147483632/' %s | llc -mtriple=x86_64-unknown-linux-gnu -O2 | FileCheck %s
; RUN: sed 's/SIZE/2147483648/' %s | not --crash llc -mtriple=x86_64-unknown-linux-gnu -O2 -o /dev/null 2>&1 | FileCheck %s --check-prefix=LARGE
; RUN: sed 's/SIZE/2147483648/; s/ tail call/ call/; s/%r$/0/' %s | not --crash llc -mtriple=x86_64-unknown-linux-gnu -O2 -o /dev/null 2>&1 | FileCheck %s --check-prefix=LARGE

; Both pushq and movq sign-extend the argument area size passed to the stub.
; LARGE: LLVM ERROR: CallFrameSizeForCJFFI is too large

@managed.CJStubGV = internal global ptr @managed
declare void @CJ_MCC_N2CStub(...)
declare !CallFrameSizeForCJFFI !1 i64 @managed(i64) "c2cj" "cfunc"

; CHECK-LABEL: wrapper:
; CHECK:       movq $2147483632, 8(%rsp)
; CHECK:       jmp CJ_MCC_N2CStub
define i64 @wrapper(i64 %x) "cfunc" "cjstub" {
  %r = tail call i64 @managed(i64 %x)
  ret i64 %r
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}
!1 = !{i64 SIZE}

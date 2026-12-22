; RUN: llc -mtriple=aarch64-linux-gnu -aarch64-cbz-offset-bits=4 < %s | FileCheck %s --check-prefixes=CHECK,FAR
; RUN: llc -mtriple=arm64-apple-ios -aarch64-cbz-offset-bits=4 < %s | FileCheck %s --check-prefixes=CHECK,FAR
; RUN: llc -mtriple=aarch64-linux-gnu -aarch64-cbz-offset-bits=5 < %s | FileCheck %s --check-prefixes=CHECK,SMALL5
; RUN: llc -mtriple=arm64-apple-ios -aarch64-cbz-offset-bits=5 < %s | FileCheck %s --check-prefixes=CHECK,SMALL5
; RUN: llc -mtriple=arm64-apple-ios -code-model=large -aarch64-cbz-offset-bits=5 < %s | FileCheck %s --check-prefixes=CHECK,LARGE5

; AsmPrinter expands these calls by callee name whether or not the caller uses
; the Cangjie GC, so branch relaxation must count the expansion in non-GC
; callers too.

@managed.CJStubGV = internal global ptr @managed
@CJ_MCC_HandleSafepoint.CJStubGV = internal global ptr @CJ_MCC_HandleSafepoint

declare void @CJ_MCC_N2CStub(...)
declare void @CJ_MCC_HandleSafepoint()

define internal i64 @managed(i64 %x) noinline "c2cj" "cfunc" gc "cangjie" {
  ret i64 %x
}

; The N2C stub call is 24 bytes, so the branch over it spans 40 bytes. Four
; offset bits reach 28.
define i64 @wrapper(i64 %x, ptr %p) "cfunc" "cjstub" {
; CHECK-LABEL: {{^_?}}wrapper:
; FAR:           cbnz x0, [[NEAR:\.?LBB[0-9_]+]]
; FAR-NEXT:      b {{\.?}}LBB
; FAR:           [[NEAR]]:
; SMALL5:        cbz x0, {{\.?}}LBB
; CHECK:         CJ_MCC_N2CStub
entry:
  %c = icmp eq i64 %x, 0
  br i1 %c, label %far, label %near

near:
  %r = call i64 @managed(i64 %x)
  store volatile i64 %r, ptr %p
  ret i64 1

far:
  store volatile i64 2, ptr %p
  store volatile i64 3, ptr %p
  ret i64 0
}

; Large-code-model Mach-O loads the stub address from the GOT, which makes the
; call 32 bytes. The branch then spans 64 bytes instead of 56, and five offset
; bits reach 60.
define i64 @wrapper_got(i64 %x, ptr %p) "cfunc" "cjstub" {
; CHECK-LABEL: {{^_?}}wrapper_got:
; SMALL5:        cbz x0, {{\.?}}LBB
; LARGE5:        cbnz x0, [[NEAR5:LBB[0-9_]+]]
; LARGE5-NEXT:   b LBB
; LARGE5:        [[NEAR5]]:
; LARGE5:        adrp x16, _CJ_MCC_N2CStub@GOTPAGE
entry:
  %c = icmp eq i64 %x, 0
  br i1 %c, label %far, label %near

near:
  call void asm sideeffect ".space 16", ""()
  %r = call i64 @managed(i64 %x)
  store volatile i64 %r, ptr %p
  ret i64 1

far:
  store volatile i64 2, ptr %p
  store volatile i64 3, ptr %p
  ret i64 0
}

; The outlined safepoint check is 24 bytes. The generated stub has no branch of
; its own, so add one to observe the size.
define void @CJ_Safepoint_Stub(i64 %x, ptr %p) {
; CHECK-LABEL: {{^_?}}CJ_Safepoint_Stub:
; FAR:           cbnz x0, [[NEAR:\.?LBB[0-9_]+]]
; FAR-NEXT:      b {{\.?}}LBB
; FAR:           [[NEAR]]:
; SMALL5:        cbz x0, {{\.?}}LBB
; CHECK:         tbnz w9, #0
entry:
  %c = icmp eq i64 %x, 0
  br i1 %c, label %far, label %near

near:
  call void @CJ_MCC_HandleSafepoint()
  store volatile i64 1, ptr %p
  ret void

far:
  store volatile i64 2, ptr %p
  store volatile i64 3, ptr %p
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}

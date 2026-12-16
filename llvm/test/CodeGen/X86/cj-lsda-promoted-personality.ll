; Cangjie functions without landing pads must not reference an LSDA from the
; CFI: EHStreamer omits CJ_except_table when there are no call sites, which
; previously left `.cfi_lsda .Lexception<N>` undefined ("Undefined temporary
; symbol"). This was hit after ThinLTO promoted the personality function to
; "__cj_personality_v0$.llvm.<hash>", which was then classified as Unknown.
; RUN: llc -mtriple=x86_64-unknown-linux-gnu < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -filetype=obj < %s -o /dev/null

declare void @g()

define internal i32 @"__cj_personality_v0$.llvm.123"(...) {
  ret i32 0
}

declare i32 @"__cj_personality_v0$"(...)

; CHECK-LABEL: promoted_nolp:
; CHECK: .cfi_startproc
; CHECK-NOT: .cfi_lsda
; CHECK: .cfi_endproc
define void @promoted_nolp() gc "cangjie" personality ptr @"__cj_personality_v0$.llvm.123" {
  call void @g()
  ret void
}

; CHECK-LABEL: unknown_nolp:
; CHECK: .cfi_startproc
; CHECK: .cfi_personality
; CHECK-NOT: .cfi_lsda
; CHECK: .cfi_endproc
define void @unknown_nolp() gc "cangjie" personality ptr @my_personality {
  call void @g()
  ret void
}

declare i32 @my_personality(...)

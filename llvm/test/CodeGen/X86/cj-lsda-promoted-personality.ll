; Cangjie functions without landing pads must not reference an LSDA from the
; CFI: EHStreamer omits CJ_except_table when there are no call sites, which
; previously left `.cfi_lsda .Lexception<N>` undefined ("Undefined temporary
; symbol"). This was hit after ThinLTO promoted the personality function to
; "__cj_personality_v0$.llvm.<hash>", which was then classified as Unknown.
;
; classifyEHPersonality only accepts a known Cangjie personality name followed
; by exactly one ThinLTO promotion suffix ".llvm.<decimal hash>". Every other
; ".llvm." name, in particular custom personalities of other languages, must
; stay Unknown and keep its force-emitted CFI personality.
; RUN: llc -mtriple=x86_64-unknown-linux-gnu < %s | FileCheck %s
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -filetype=obj < %s -o /dev/null

declare void @g()

define internal i32 @"__cj_personality_v0$.llvm.123"(...) {
  ret i32 0
}

declare i32 @"__cj_personality_v0$"(...)
declare i32 @"__cj_personality_v0.llvm.17473817451366713395"(...)
declare i32 @"__cj_personality_v0$.llvm.custom"(...)
declare i32 @"__cj_personality_v0$.llvm."(...)
declare i32 @"__cj_personality_v0$.llvm.1.llvm.2"(...)
declare i32 @"__gxx_personality_v0.llvm.custom"(...)
declare i32 @"__gxx_personality_v0.llvm.17473817451366713395"(...)
declare i32 @my_personality(...)

; Accepted: promoted Cangjie personality, classified as Cangjie, which is a
; no-op without invokes, so neither a personality nor an LSDA is emitted.
; CHECK-LABEL: promoted_nolp:
; CHECK: .cfi_startproc
; CHECK-NOT: .cfi_personality
; CHECK-NOT: .cfi_lsda
; CHECK: .cfi_endproc
define void @promoted_nolp() gc "cangjie" personality ptr @"__cj_personality_v0$.llvm.123" {
  call void @g()
  ret void
}

; CHECK-LABEL: promoted_nodollar_nolp:
; CHECK: .cfi_startproc
; CHECK-NOT: .cfi_personality
; CHECK-NOT: .cfi_lsda
; CHECK: .cfi_endproc
define void @promoted_nodollar_nolp() gc "cangjie" personality ptr @"__cj_personality_v0.llvm.17473817451366713395" {
  call void @g()
  ret void
}

; Positive control: an unknown personality is force-emitted.
; CHECK-LABEL: unknown_nolp:
; CHECK: .cfi_startproc
; CHECK: .cfi_personality
; CHECK-NOT: .cfi_lsda
; CHECK: .cfi_endproc
define void @unknown_nolp() gc "cangjie" personality ptr @my_personality {
  call void @g()
  ret void
}

; Rejected: not a decimal promotion hash.
; CHECK-LABEL: cj_custom_suffix_nolp:
; CHECK: .cfi_startproc
; CHECK: .cfi_personality {{.*}}__cj_personality_v0$.llvm.custom
; CHECK-NOT: .cfi_lsda
; CHECK: .cfi_endproc
define void @cj_custom_suffix_nolp() gc "cangjie" personality ptr @"__cj_personality_v0$.llvm.custom" {
  call void @g()
  ret void
}

; Rejected: empty promotion hash.
; CHECK-LABEL: cj_empty_suffix_nolp:
; CHECK: .cfi_startproc
; CHECK: .cfi_personality
; CHECK-NOT: .cfi_lsda
; CHECK: .cfi_endproc
define void @cj_empty_suffix_nolp() gc "cangjie" personality ptr @"__cj_personality_v0$.llvm." {
  call void @g()
  ret void
}

; Rejected: only the rightmost promotion suffix is stripped, so the base is
; not an exact Cangjie personality name (same as the baseline full-name match).
; CHECK-LABEL: cj_double_suffix_nolp:
; CHECK: .cfi_startproc
; CHECK: .cfi_personality {{.*}}__cj_personality_v0$.llvm.1.llvm.2
; CHECK-NOT: .cfi_lsda
; CHECK: .cfi_endproc
define void @cj_double_suffix_nolp() gc "cangjie" personality ptr @"__cj_personality_v0$.llvm.1.llvm.2" {
  call void @g()
  ret void
}

; Rejected: a custom C++ personality whose name merely starts with a known
; name. It is not GNU_CXX, so the personality must still be force-emitted.
; CHECK-LABEL: gxx_custom_nolp:
; CHECK: .cfi_startproc
; CHECK: .cfi_personality {{.*}}__gxx_personality_v0.llvm.custom
; CHECK: .cfi_endproc
define void @gxx_custom_nolp() uwtable personality ptr @"__gxx_personality_v0.llvm.custom" {
  call void @g()
  ret void
}

; Rejected: a promotion-shaped suffix on a non-Cangjie personality keeps the
; baseline full-name classification (Unknown).
; CHECK-LABEL: gxx_promoted_nolp:
; CHECK: .cfi_startproc
; CHECK: .cfi_personality {{.*}}__gxx_personality_v0.llvm.17473817451366713395
; CHECK: .cfi_endproc
define void @gxx_promoted_nolp() uwtable personality ptr @"__gxx_personality_v0.llvm.17473817451366713395" {
  call void @g()
  ret void
}

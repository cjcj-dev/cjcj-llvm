; REQUIRES: x86-registered-target
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu < %s | FileCheck %s

; Reflection metadata dispatch must follow dedicated global attributes
; ("CFileReflectPkgInfo", "CFileReflectStr", "CFileReflect") rather than
; .packageInfo / .reflectStr symbol suffixes.

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"

%PkgInfo = type { ptr, ptr }
%OtherInfo = type { ptr }

; Declared first with no .reflectStr suffix: must still be placed in
; ReflectStrGV (emitted after ReflectOtherGV inside cjmeta_reflect_gv).
@alpha_str = internal global [4 x i8] c"abc\00", align 1 #2

; Named with .packageInfo suffix but carrying "CFileReflect" (not
; "CFileReflectPkgInfo"): must go to cjmeta_reflect_gv, NOT cjmeta_reflect_pkginfo.
@beta_other.packageInfo = internal global %OtherInfo { ptr @alpha_str }, align 8 #1

; Named without .packageInfo suffix but carrying "CFileReflectPkgInfo":
; must go to cjmeta_reflect_pkginfo and emit PC-relative .LRef offsets.
@gamma_pkg = global %PkgInfo { ptr @alpha_str, ptr @beta_other.packageInfo }, align 8 #0

define void @dummy() gc "cangjie" {
entry:
  ret void
}

attributes #0 = { "CFileReflectPkgInfo" }
attributes #1 = { "CFileReflect" }
attributes #2 = { "CFileReflectStr" }

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"reflect_attr_test"}

; CHECK: .section cjmeta_reflect_pkginfo
; CHECK: .LRef.gamma_pkg:
; CHECK-NEXT: gamma_pkg:
; CHECK: .quad .LRef.alpha_str-.Ltmp
; CHECK: .quad .LRef.beta_other.packageInfo-.Ltmp
; CHECK-NOT: beta_other.packageInfo:

; CHECK: .section cjmeta_reflect_gv
; CHECK: .LRef.beta_other.packageInfo:
; CHECK-NEXT: beta_other.packageInfo:
; CHECK: .quad .LRef.alpha_str-.Ltmp
; CHECK: .LRef.alpha_str:
; CHECK-NEXT: alpha_str:

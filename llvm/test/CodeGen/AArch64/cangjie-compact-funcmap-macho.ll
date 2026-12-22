; RUN: llc -mtriple=arm64-apple-macosx11 %s -o %t.s
; RUN: FileCheck %s < %t.s
; RUN: llvm-mc -triple=arm64-apple-macosx11 -filetype=obj %t.s -o %t.roundtrip
; RUN: llc -mtriple=arm64-apple-macosx11 -filetype=obj %s -o %t
; RUN: llvm-readobj -r %t | FileCheck %s --check-prefix=RELOC
; RUN: llc -mtriple=arm64-apple-ios14 -filetype=obj %s -o %t.ios

; Force a temporary name on the first private function. There is no earlier
; atom for Lfunc_begin to borrow when the writer emits the subtractor pair.
; CHECK:      Lhidden:
; CHECK-NEXT: [[START:lcj_atom[0-9]+]]:
; CHECK:      .section __DATA_CONST,__cjfuncmap3,regular,live_support
; CHECK-NEXT: .p2align 3
; CHECK-NEXT: [[PRIVATE:lcj_atom[0-9]+]]:
; CHECK-NEXT: .long [[START]]-[[PRIVATE]]
; CHECK-NEXT: .long ___cj_method_desc.Lhidden-[[PRIVATE]]
; CHECK:      [[LOCAL:lcj_atom[0-9]+]]:
; CHECK-NEXT: .long Lfunc_begin{{[0-9]+}}-[[LOCAL]]
; CHECK-NEXT: .long ___cj_method_desc._local-[[LOCAL]]
; CHECK:      .private_extern ___cj_funcmap._shared
; CHECK-NEXT: .weak_definition ___cj_funcmap._shared
; CHECK-NEXT: ___cj_funcmap._shared:
; CHECK:      .private_extern ___cj_funcmap._weakfn
; CHECK-NEXT: .weak_definition ___cj_funcmap._weakfn
; CHECK-NEXT: ___cj_funcmap._weakfn:
; CHECK:      .private_extern ___cj_funcmap._exported
; CHECK-NEXT: ___cj_funcmap._exported:
; CHECK-NEXT: .long Lfunc_begin{{[0-9]+}}-___cj_funcmap._exported
; CHECK-NEXT: .long ___cj_method_desc._exported-___cj_funcmap._exported

; RELOC:      __cjfuncmap3 {
; RELOC:      0x4 0 2 1 ARM64_RELOC_SUBTRACTOR 0 [[ENTRY:ltmp[0-9]+]]
; RELOC-NEXT: 0x4 0 2 1 ARM64_RELOC_UNSIGNED 0 ___cj_method_desc.Lhidden
; RELOC-NEXT: 0x0 0 2 1 ARM64_RELOC_SUBTRACTOR 0 [[ENTRY]]
; RELOC-NEXT: 0x0 0 2 1 ARM64_RELOC_UNSIGNED 0 ltmp

define private void @"\01Lhidden"() "gc-leaf-function" gc "cangjie" {
  ret void
}

define internal void @local() gc "cangjie" {
  ret void
}

define linkonce_odr void @shared() gc "cangjie" {
  ret void
}

define weak void @weakfn() gc "cangjie" {
  ret void
}

define void @exported() gc "cangjie" {
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"pkgA"}

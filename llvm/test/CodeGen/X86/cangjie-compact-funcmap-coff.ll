; RUN: llc -mtriple=x86_64-pc-windows-msvc %s -o - | FileCheck %s
; RUN: llc -mtriple=x86_64-pc-windows-msvc -filetype=obj %s -o %t
; RUN: llvm-readobj -r --symbols --section-data --sections %t | FileCheck %s --check-prefix=OBJ
; RUN: llc -mtriple=x86_64-w64-mingw32 -filetype=obj %s -o %t.gnu
; RUN: llvm-readobj -r --symbols --section-data --sections %t.gnu | FileCheck %s --check-prefix=OBJ
; RUN: llc -mtriple=x86_64-pc-windows-msvc -cj-legacy-funcmap %s -o - | FileCheck %s --check-prefix=V2

; CHECK:      .section .cjfuncmap3$m,"dr"
; CHECK-NEXT: .p2align 3
; CHECK-NEXT: [[BASE:\.Ltmp[0-9]+]]:
; CHECK-NEXT: .long .Lfunc_begin0-[[BASE]]
; CHECK-NEXT: .long .Lmethod_desc.exported-[[BASE]]
; CHECK:      .section .cjfuncmap3$m,"dr",associative,shared

; REL32 uses the end of each field as its PC, so the in-place addends
; for targets at section offset zero must be +4 and +8.
; OBJ:      Name: .cjfuncmap3$m
; OBJ:      RawDataSize: 8
; OBJ:      IMAGE_SCN_ALIGN_8BYTES
; OBJ:      IMAGE_SCN_MEM_READ
; OBJ-NOT:  IMAGE_SCN_MEM_WRITE
; OBJ:      0000: 04000000 08000000
; OBJ:      Name: .cjfuncmap3$m
; OBJ:      RawDataSize: 8
; OBJ:      IMAGE_SCN_ALIGN_8BYTES
; OBJ:      IMAGE_SCN_LNK_COMDAT
; OBJ:      IMAGE_SCN_MEM_READ
; OBJ-NOT:  IMAGE_SCN_MEM_WRITE
; OBJ:      SectionData (
; OBJ:      .cjfuncmap3$m {
; OBJ-NEXT: 0x0 IMAGE_REL_AMD64_REL32 .text
; OBJ-NEXT: 0x4 IMAGE_REL_AMD64_REL32 .cjmthd$m
; OBJ-NEXT: }
; OBJ:      Name: .cjfuncmap3$m
; OBJ:      Selection: Associative
; OBJ-NEXT: AssocSection: .text

; V2:      .section .cjfuncmap$m,"dw"
; V2-NEXT: .p2align 3
; V2-NEXT: .quad .Lfunc_begin0
; V2-NEXT: .quad .Lmethod_desc.exported

$shared = comdat any

define void @exported() gc "cangjie" {
  ret void
}

define linkonce_odr void @shared() comdat gc "cangjie" {
  ret void
}

; RUN: llc -mtriple=x86_64-linux-gnu -relocation-model=pic -function-sections %s -o - | FileCheck %s
; RUN: llc -mtriple=x86_64-linux-gnu -relocation-model=pic -function-sections -filetype=obj %s -o %t
; RUN: llvm-readobj -S -r --section-groups %t | FileCheck %s --check-prefix=OBJ
; RUN: llc -mtriple=i386-linux-gnu -relocation-model=pic -function-sections %s -o - | FileCheck %s
; RUN: llc -mtriple=x86_64-linux-gnu -cj-legacy-funcmap %s -o - | FileCheck %s --check-prefix=V2

; Both words are relative to the same label, even in a shared object.
; Compact V3 entries use SHF_LINK_ORDER linked to their function begin symbol
; so --gc-sections drops entries for unreferenced functions.
; CHECK:      .section cjmeta_funcmap3,"ao",@progbits,exported,unique,
; CHECK-NEXT: .p2align 3
; CHECK-NEXT: [[BASE:\.Ltmp[0-9]+]]:
; CHECK-NEXT: .long .Lfunc_begin0-[[BASE]]
; CHECK-NEXT: .long .Lmethod_desc.exported-[[BASE]]
; CHECK:      .section cjmeta_funcmap3,"aoG",@progbits,shared,shared,comdat,unique,
; CHECK-NEXT: .p2align 3
; CHECK-NEXT: [[GROUP:\.Ltmp[0-9]+]]:
; CHECK-NEXT: .long .Lfunc_begin2-[[GROUP]]
; CHECK-NEXT: .long .Lmethod_desc.shared-[[GROUP]]

; OBJ:      Name: cjmeta_funcmap3
; OBJ:      Flags [
; OBJ-NEXT:   SHF_ALLOC
; OBJ-NEXT:   SHF_LINK_ORDER
; OBJ-NEXT: ]
; OBJ:      Link: {{[1-9][0-9]*}}
; OBJ:      Name: cjmeta_funcmap3
; OBJ:      Flags [
; OBJ-NEXT:   SHF_ALLOC
; OBJ-NEXT:   SHF_LINK_ORDER
; OBJ-NEXT: ]
; OBJ:      Link: {{[1-9][0-9]*}}
; OBJ:      Name: cjmeta_funcmap3
; OBJ:      Flags [
; OBJ-NEXT:   SHF_ALLOC
; OBJ-NEXT:   SHF_GROUP
; OBJ-NEXT:   SHF_LINK_ORDER
; OBJ-NEXT: ]
; OBJ:      Link: {{[1-9][0-9]*}}
; OBJ:      .relacjmeta_funcmap3 {
; OBJ-NEXT: 0x0 R_X86_64_PC32 .text.exported 0x0
; OBJ-NEXT: 0x4 R_X86_64_PC32 cjmeta_methodinfo 0x4
; OBJ-NEXT: }
; OBJ:      .relacjmeta_funcmap3 {
; OBJ-NEXT: 0x0 R_X86_64_PC32 .text.local 0x0
; OBJ-NEXT: 0x4 R_X86_64_PC32 cjmeta_methodinfo 0x4
; OBJ-NEXT: }
; OBJ:      .relacjmeta_funcmap3 {
; OBJ-NEXT: 0x0 R_X86_64_PC32 .text.shared 0x0
; OBJ-NEXT: 0x4 R_X86_64_PC32 cjmeta_methodinfo 0x4
; OBJ-NEXT: }
; OBJ:      Signature: shared
; OBJ:      cjmeta_funcmap3 (

; V2:      .section cjmeta_funcmap,"awR",@progbits
; V2-NEXT: .p2align 3
; V2-NEXT: .quad .Lfunc_begin0
; V2-NEXT: .quad .Lmethod_desc.exported

$shared = comdat any

define void @exported() gc "cangjie" {
  ret void
}

define internal void @local() gc "cangjie" {
  ret void
}

define linkonce_odr void @shared() comdat gc "cangjie" {
  ret void
}

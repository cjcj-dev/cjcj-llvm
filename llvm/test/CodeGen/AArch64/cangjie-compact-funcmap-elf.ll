; RUN: llc -mtriple=aarch64-linux-gnu -relocation-model=pic -function-sections %s -o - | FileCheck %s
; RUN: llc -mtriple=aarch64-linux-gnu -relocation-model=pic -function-sections -filetype=obj %s -o %t
; RUN: llvm-readobj -S -r --section-groups %t | FileCheck %s --check-prefix=OBJ
; RUN: llc -mtriple=aarch64-linux-gnu -cj-legacy-funcmap %s -o - | FileCheck %s --check-prefix=V2
; RUN: llc -mtriple=aarch64-linux-gnu -relocation-model=pic -function-sections %s -o - | FileCheck %s --check-prefix=SIZE
; RUN: llc -mtriple=aarch64-linux-gnu -cj-legacy-funcmap %s -o - | FileCheck %s --check-prefix=SIZE
; RUN: llvm-readobj -x cjmeta_methodinfo %t | FileCheck %s --check-prefix=HEX

; Both words are relative to the same label, even in a shared object.
; Compact V3 entries use SHF_LINK_ORDER linked to their function begin symbol
; so --gc-sections drops entries for unreferenced functions.
; CHECK:      .section cjmeta_funcmap3,"ao",@progbits,exported,unique,
; CHECK-NEXT: .p2align 3
; CHECK-NEXT: [[BASE:\.Ltmp[0-9]+]]:
; CHECK-NEXT: .word .Lfunc_begin0-[[BASE]]
; CHECK-NEXT: .word .Lmethod_desc.exported-[[BASE]]
; CHECK:      .section cjmeta_funcmap3,"aoG",@progbits,shared,shared,comdat,unique,
; CHECK-NEXT: .p2align 3
; CHECK-NEXT: [[GROUP:\.Ltmp[0-9]+]]:
; CHECK-NEXT: .word .Lfunc_begin2-[[GROUP]]
; CHECK-NEXT: .word .Lmethod_desc.shared-[[GROUP]]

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
; OBJ-NEXT: 0x0 R_AARCH64_PREL32 .text.exported 0x0
; OBJ-NEXT: 0x4 R_AARCH64_PREL32 cjmeta_methodinfo 0x4
; OBJ-NEXT: }
; OBJ:      .relacjmeta_funcmap3 {
; OBJ-NEXT: 0x0 R_AARCH64_PREL32 .text.local 0x0
; OBJ-NEXT: 0x4 R_AARCH64_PREL32 cjmeta_methodinfo 0x4
; OBJ-NEXT: }
; OBJ:      .relacjmeta_funcmap3 {
; OBJ-NEXT: 0x0 R_AARCH64_PREL32 .text.shared 0x0
; OBJ-NEXT: 0x4 R_AARCH64_PREL32 cjmeta_methodinfo 0x4
; OBJ-NEXT: }
; OBJ:      Signature: shared
; OBJ:      cjmeta_funcmap3 (

; V2:      .section cjmeta_funcmap,"awR",@progbits
; V2-NEXT: .p2align 3
; V2-NEXT: .xword .Lfunc_begin0
; V2-NEXT: .xword .Lmethod_desc.exported

; The second descriptor word is codeSize. The runtime drops every function whose
; size is zero, so it must be the distance between the begin and end labels.
; SIZE:      .Lmethod_desc.exported:
; SIZE-NEXT: .word .Lstack_map.exported-.Lmethod_desc.exported
; SIZE-NOT:  .word 0{{$}}
; SIZE-NEXT: .word .Lfunc_end0-.Lfunc_begin0{{$}}
; SIZE:      .Lmethod_desc.local:
; SIZE-NEXT: .word .Lstack_map.local-.Lmethod_desc.local
; SIZE-NOT:  .word 0{{$}}
; SIZE-NEXT: .word .Lfunc_end1-.Lfunc_begin1{{$}}
; SIZE:      .Lmethod_desc.shared:
; SIZE-NEXT: .word .Lstack_map.shared-.Lmethod_desc.shared
; SIZE-NOT:  .word 0{{$}}
; SIZE-NEXT: .word .Lfunc_end2-.Lfunc_begin2{{$}}

; Each function is shorter than 256 bytes, so only the low byte is non-zero.
; HEX:      Hex dump of section 'cjmeta_methodinfo':
; HEX-NEXT: 0x00000000 00000000 {{([1-9a-f][0-9a-f]|0[1-9a-f])000000}}
; HEX:      Hex dump of section 'cjmeta_methodinfo':
; HEX-NEXT: 0x00000000 00000000 {{([1-9a-f][0-9a-f]|0[1-9a-f])000000}}
; HEX:      Hex dump of section 'cjmeta_methodinfo':
; HEX-NEXT: 0x00000000 00000000 {{([1-9a-f][0-9a-f]|0[1-9a-f])000000}}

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

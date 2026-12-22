; RUN: llc -mtriple=aarch64-pc-windows-msvc %s -o - | FileCheck %s
; RUN: llc -mtriple=aarch64-pc-windows-msvc %s -o - | FileCheck %s --check-prefix=SIZE
; RUN: llc -mtriple=aarch64-pc-windows-msvc -cj-legacy-funcmap %s -o - | FileCheck %s --check-prefix=SIZE
; RUN: llc -mtriple=aarch64-pc-windows-msvc -filetype=obj %s -o %t
; RUN: llvm-readobj -x '.cjmthd$m' %t | FileCheck %s --check-prefix=HEX

; CHECK:      .section .cjfuncmap3$m,"dr"
; CHECK-NEXT: .p2align 3
; CHECK-NEXT: [[BASE:\.Ltmp[0-9]+]]:
; CHECK-NEXT: .word .Lfunc_begin0-[[BASE]]
; CHECK-NEXT: .word .Lmethod_desc.exported-[[BASE]]
; CHECK:      .section .cjfuncmap3$m,"dr",associative,shared
; CHECK-NEXT: .p2align 3
; CHECK-NEXT: [[GROUP:\.Ltmp[0-9]+]]:
; CHECK-NEXT: .word .Lfunc_begin1-[[GROUP]]
; CHECK-NEXT: .word .Lmethod_desc.shared-[[GROUP]]

; The second descriptor word is codeSize. The runtime drops every function whose
; size is zero, so it must be the distance between the begin and end labels.
; SIZE:      .Lmethod_desc.exported:
; SIZE-NEXT: .word .Lstack_map.exported-.Lmethod_desc.exported
; SIZE-NOT:  .word 0{{$}}
; SIZE-NEXT: .word .Lfunc_end0-.Lfunc_begin0{{$}}
; SIZE:      .Lmethod_desc.shared:
; SIZE-NEXT: .word .Lstack_map.shared-.Lmethod_desc.shared
; SIZE-NOT:  .word 0{{$}}
; SIZE-NEXT: .word .Lfunc_end1-.Lfunc_begin1{{$}}

; Both functions are a single four-byte ret. Descriptors are 32 bytes apart.
; HEX:      Hex dump of section '.cjmthd$m':
; HEX-NEXT: 0x00000000 {{[0-9a-f]+}} 04000000
; HEX:      0x00000020 {{[0-9a-f]+}} 04000000

$shared = comdat any

define void @exported() gc "cangjie" {
  ret void
}

define linkonce_odr void @shared() comdat gc "cangjie" {
  ret void
}

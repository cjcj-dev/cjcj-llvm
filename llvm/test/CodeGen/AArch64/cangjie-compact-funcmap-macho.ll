; RUN: llc -mtriple=arm64-apple-macosx11 %s -o %t.s
; RUN: FileCheck %s < %t.s
; RUN: llvm-mc -triple=arm64-apple-macosx11 -filetype=obj %t.s -o %t.roundtrip
; RUN: llc -mtriple=arm64-apple-macosx11 -filetype=obj %s -o %t
; RUN: llvm-readobj -r %t | FileCheck %s --check-prefix=RELOC
; RUN: llc -mtriple=arm64-apple-ios14 -filetype=obj %s -o %t.ios
; RUN: FileCheck %s --check-prefix=SIZE < %t.s
; RUN: llvm-readobj -x __cjmethodinfo %t | FileCheck %s --check-prefix=HEX
; RUN: llvm-readobj -x __cjmethodinfo %t.roundtrip | FileCheck %s --check-prefix=HEX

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

; The second descriptor word is codeSize. The runtime drops every function whose
; size is zero, so it must be the distance between the begin and end labels.
; A private function starts at a linker-visible atom instead of Lfunc_begin.
; SIZE:      {{^}}Lhidden:
; SIZE-NEXT: [[HIDDEN:lcj_atom[0-9]+]]:
; SIZE:      [[HIDDEN_END:Lfunc_end[0-9]+]]:
; SIZE:      {{^}}_local:
; SIZE-NEXT: [[LOCAL:Lfunc_begin[0-9]+]]:
; SIZE:      [[LOCAL_END:Lfunc_end[0-9]+]]:
; SIZE:      {{^}}_shared:
; SIZE-NEXT: [[SHARED:Lfunc_begin[0-9]+]]:
; SIZE:      [[SHARED_END:Lfunc_end[0-9]+]]:
; SIZE:      {{^}}_weakfn:
; SIZE-NEXT: [[WEAK:Lfunc_begin[0-9]+]]:
; SIZE:      [[WEAK_END:Lfunc_end[0-9]+]]:
; SIZE:      {{^}}_exported:
; SIZE-NEXT: [[EXPORTED:Lfunc_begin[0-9]+]]:
; SIZE:      [[EXPORTED_END:Lfunc_end[0-9]+]]:
; SIZE:      ___cj_method_desc.Lhidden:
; SIZE-NEXT: .long .Lstack_map.Lhidden-___cj_method_desc.Lhidden
; SIZE-NOT:  .long 0{{$}}
; SIZE-NEXT: .long [[HIDDEN_END]]-[[HIDDEN]]{{$}}
; SIZE:      ___cj_method_desc._local:
; SIZE-NEXT: .long .Lstack_map._local-___cj_method_desc._local
; SIZE-NOT:  .long 0{{$}}
; SIZE-NEXT: .long [[LOCAL_END]]-[[LOCAL]]{{$}}
; SIZE:      ___cj_method_desc._shared:
; SIZE-NEXT: .long .Lstack_map._shared-___cj_method_desc._shared
; SIZE-NOT:  .long 0{{$}}
; SIZE-NEXT: .long [[SHARED_END]]-[[SHARED]]{{$}}
; SIZE:      ___cj_method_desc._weakfn:
; SIZE-NEXT: .long .Lstack_map._weakfn-___cj_method_desc._weakfn
; SIZE-NOT:  .long 0{{$}}
; SIZE-NEXT: .long [[WEAK_END]]-[[WEAK]]{{$}}
; SIZE:      ___cj_method_desc._exported:
; SIZE-NEXT: .long .Lstack_map._exported-___cj_method_desc._exported
; SIZE-NOT:  .long 0{{$}}
; SIZE-NEXT: .long [[EXPORTED_END]]-[[EXPORTED]]{{$}}

; Descriptors are 40 bytes apart. Each function is shorter than 256 bytes, so
; only the low byte of codeSize is non-zero.
; HEX:      Hex dump of section '__cjmethodinfo':
; HEX-NEXT: 0x{{[0-9a-f]+}} {{[0-9a-f]+}} {{([1-9a-f][0-9a-f]|0[1-9a-f])000000}}
; HEX-NEXT: 0x{{[0-9a-f]+}}
; HEX-NEXT: 0x{{[0-9a-f]+}} {{[0-9a-f]+}} {{[0-9a-f]+}} {{[0-9a-f]+}} {{([1-9a-f][0-9a-f]|0[1-9a-f])000000}}
; HEX-NEXT: 0x{{[0-9a-f]+}}
; HEX-NEXT: 0x{{[0-9a-f]+}}
; HEX-NEXT: 0x{{[0-9a-f]+}} {{[0-9a-f]+}} {{([1-9a-f][0-9a-f]|0[1-9a-f])000000}}
; HEX-NEXT: 0x{{[0-9a-f]+}}
; HEX-NEXT: 0x{{[0-9a-f]+}} {{[0-9a-f]+}} {{[0-9a-f]+}} {{[0-9a-f]+}} {{([1-9a-f][0-9a-f]|0[1-9a-f])000000}}
; HEX-NEXT: 0x{{[0-9a-f]+}}
; HEX-NEXT: 0x{{[0-9a-f]+}}
; HEX-NEXT: 0x{{[0-9a-f]+}} {{[0-9a-f]+}} {{([1-9a-f][0-9a-f]|0[1-9a-f])000000}}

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

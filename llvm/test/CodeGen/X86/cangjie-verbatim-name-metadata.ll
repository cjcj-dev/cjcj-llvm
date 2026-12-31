; RUN: llc -mtriple=x86_64-unknown-linux-gnu %s -o - | FileCheck %s --check-prefix=ELF
; RUN: llc -mtriple=x86_64-apple-macosx11 %s -o - | FileCheck %s --check-prefix=MACHO
; RUN: llc -mtriple=x86_64-pc-windows-msvc %s -o - | FileCheck %s --check-prefix=COFF

; Verify that Cangjie method descriptors and stack-trace metadata look up the
; recorded IR Function directly rather than reverse-mapping MCSymbol names.
; In particular:
; - ELF and COFF verbatim "\01..." functions keep CJFuncFlagReturnPoll (bit 0)
;   and their stack-trace strings.
; - Mach-O verbatim "\01_verbatim" keeps its stack-trace strings.
; - Mach-O verbatim "\01xplain" is not mis-resolved to "@plain" (which has
;   cj_stack_trace_omit and debug info).

; ELF-LABEL: .Lmethod_desc.plain:
; ELF-NEXT:  .long .Lstack_map.plain-.Lmethod_desc.plain
; ELF-NEXT:  .long .Lfunc_end0-.Lfunc_begin0
; ELF-NEXT:  .long [[EMPTY:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc.plain
; ELF-NEXT:  .long [[EMPTY]]-.Lmethod_desc.plain
; ELF-NEXT:  .long [[EMPTY]]-.Lmethod_desc.plain
; ELF-NEXT:  .long 0
; ELF:       .org .Lmethod_desc.plain+28, 0
; ELF-NEXT:  .long 3

; ELF-LABEL: .Lmethod_desc.xplain:
; ELF-NEXT:  .long .Lstack_map.xplain-.Lmethod_desc.xplain
; ELF-NEXT:  .long .Lfunc_end1-.Lfunc_begin1
; ELF-NEXT:  .long [[XPLAIN:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc.xplain
; ELF-NEXT:  .long [[EMPTY]]-.Lmethod_desc.xplain
; ELF-NEXT:  .long [[EMPTY]]-.Lmethod_desc.xplain
; ELF-NEXT:  .long .Lstr_pool_dict_offsets-.Lmethod_desc.xplain
; ELF:       .org .Lmethod_desc.xplain+28, 0
; ELF-NEXT:  .long 3

; ELF-LABEL: .Lmethod_desc._verbatim:
; ELF-NEXT:  .long .Lstack_map._verbatim-.Lmethod_desc._verbatim
; ELF-NEXT:  .long .Lfunc_end2-.Lfunc_begin2
; ELF-NEXT:  .long [[VERB:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc._verbatim
; ELF-NEXT:  .long [[DIR:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc._verbatim
; ELF-NEXT:  .long [[FILE:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc._verbatim
; ELF-NEXT:  .long .Lstr_pool_dict_offsets-.Lmethod_desc._verbatim
; ELF:       .org .Lmethod_desc._verbatim+28, 0
; ELF-NEXT:  .long 3

; ELF-LABEL: .Lstr_pool_dict.1:
; ELF-NEXT:  .ascii "xplain,"
; ELF-NEXT:  .ascii "_verbatim,"
; ELF-NEXT:  .ascii "/d,"
; ELF-NEXT:  .ascii "a.cj,"

; MACHO-LABEL: ___cj_method_desc._plain:
; MACHO-NEXT:  .long .Lstack_map._plain-___cj_method_desc._plain
; MACHO-NEXT:  .long Lfunc_end0-Lfunc_begin0
; MACHO-NEXT:  .long [[MEMPTY:\.Lstr_pool\.[0-9]+]]-___cj_method_desc._plain
; MACHO-NEXT:  .long [[MEMPTY]]-___cj_method_desc._plain
; MACHO-NEXT:  .long [[MEMPTY]]-___cj_method_desc._plain
; MACHO-NEXT:  .long 0
; MACHO:       .org ___cj_method_desc._plain+32, 0
; MACHO-NEXT:  .long 3

; MACHO-LABEL: ___cj_method_desc.xplain:
; MACHO-NEXT:  .long .Lstack_map.xplain-___cj_method_desc.xplain
; MACHO-NEXT:  .long Lfunc_end1-Lfunc_begin1
; MACHO-NEXT:  .long [[MXPLAIN:\.Lstr_pool\.[0-9]+]]-___cj_method_desc.xplain
; MACHO-NEXT:  .long [[MEMPTY]]-___cj_method_desc.xplain
; MACHO-NEXT:  .long [[MEMPTY]]-___cj_method_desc.xplain
; MACHO-NEXT:  .long .Lstr_pool_dict_offsets-___cj_method_desc.xplain
; MACHO:       .org ___cj_method_desc.xplain+32, 0
; MACHO-NEXT:  .long 3

; MACHO-LABEL: ___cj_method_desc._verbatim:
; MACHO-NEXT:  .long .Lstack_map._verbatim-___cj_method_desc._verbatim
; MACHO-NEXT:  .long Lfunc_end2-Lfunc_begin2
; MACHO-NEXT:  .long [[MVERB:\.Lstr_pool\.[0-9]+]]-___cj_method_desc._verbatim
; MACHO-NEXT:  .long [[MDIR:\.Lstr_pool\.[0-9]+]]-___cj_method_desc._verbatim
; MACHO-NEXT:  .long [[MFILE:\.Lstr_pool\.[0-9]+]]-___cj_method_desc._verbatim
; MACHO-NEXT:  .long .Lstr_pool_dict_offsets-___cj_method_desc._verbatim
; MACHO:       .org ___cj_method_desc._verbatim+32, 0
; MACHO-NEXT:  .long 3

; MACHO-LABEL: .Lstr_pool_dict.1:
; MACHO-NEXT:  .ascii "xplain,"
; MACHO-NEXT:  .ascii "_verbatim,"
; MACHO-NEXT:  .ascii "/d,"
; MACHO-NEXT:  .ascii "a.cj,"

; COFF-LABEL: .Lmethod_desc.plain:
; COFF-NEXT:  .long .Lstack_map.plain-.Lmethod_desc.plain
; COFF-NEXT:  .long .Lfunc_end0-.Lfunc_begin0
; COFF-NEXT:  .long [[CEMPTY:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc.plain
; COFF-NEXT:  .long [[CEMPTY]]-.Lmethod_desc.plain
; COFF-NEXT:  .long [[CEMPTY]]-.Lmethod_desc.plain
; COFF-NEXT:  .long 0
; COFF:       .org .Lmethod_desc.plain+28, 0
; COFF-NEXT:  .long 3

; COFF-LABEL: .Lmethod_desc.xplain:
; COFF-NEXT:  .long .Lstack_map.xplain-.Lmethod_desc.xplain
; COFF-NEXT:  .long .Lfunc_end1-.Lfunc_begin1
; COFF-NEXT:  .long [[CXPLAIN:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc.xplain
; COFF-NEXT:  .long [[CEMPTY]]-.Lmethod_desc.xplain
; COFF-NEXT:  .long [[CEMPTY]]-.Lmethod_desc.xplain
; COFF-NEXT:  .long .Lstr_pool_dict_offsets-.Lmethod_desc.xplain
; COFF:       .org .Lmethod_desc.xplain+28, 0
; COFF-NEXT:  .long 3

; COFF-LABEL: .Lmethod_desc._verbatim:
; COFF-NEXT:  .long .Lstack_map._verbatim-.Lmethod_desc._verbatim
; COFF-NEXT:  .long .Lfunc_end2-.Lfunc_begin2
; COFF-NEXT:  .long [[CVERB:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc._verbatim
; COFF-NEXT:  .long [[CDIR:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc._verbatim
; COFF-NEXT:  .long [[CFILE:\.Lstr_pool\.[0-9]+]]-.Lmethod_desc._verbatim
; COFF-NEXT:  .long .Lstr_pool_dict_offsets-.Lmethod_desc._verbatim
; COFF:       .org .Lmethod_desc._verbatim+28, 0
; COFF-NEXT:  .long 3

define void @plain() "cj_stack_trace_omit" gc "cangjie" !dbg !4 {
  ret void
}

define void @"\01xplain"() gc "cangjie" {
  ret void
}

define void @"\01_verbatim"() gc "cangjie" !dbg !6 {
  ret void
}

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!2, !3}
!0 = distinct !DICompileUnit(language: DW_LANG_C, file: !1, producer: "x", emissionKind: FullDebug)
!1 = !DIFile(filename: "a.cj", directory: "/d")
!2 = !{i32 2, !"Debug Info Version", i32 3}
!3 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
!4 = distinct !DISubprogram(name: "plain", file: !1, line: 1, type: !8, unit: !0, spFlags: DISPFlagDefinition)
!6 = distinct !DISubprogram(name: "verbatim", file: !1, line: 3, type: !8, unit: !0, spFlags: DISPFlagDefinition)
!8 = !DISubroutineType(types: !9)
!9 = !{null}

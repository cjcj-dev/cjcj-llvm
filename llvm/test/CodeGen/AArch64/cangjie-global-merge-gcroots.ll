; RUN: llc -O2 -mtriple=aarch64-unknown-linux-gnu %s -o - | FileCheck %s --check-prefix=ELF --implicit-check-not=_MergedGlobals.1
; RUN: llc -O3 -mtriple=aarch64-unknown-linux-gnu %s -o - | FileCheck %s --check-prefix=ELF --implicit-check-not=_MergedGlobals.1
; RUN: llc -O2 -mtriple=arm64-apple-darwin %s -o - | FileCheck %s --check-prefix=MACHO --implicit-check-not=_MergedGlobals.1
; RUN: llc -O3 -mtriple=arm64-apple-darwin %s -o - | FileCheck %s --check-prefix=MACHO --implicit-check-not=_MergedGlobals.1
; RUN: llc -O2 -mtriple=arm64-apple-darwin -filetype=obj %s -o - | llvm-objdump --macho --syms - | FileCheck %s --check-prefix=MACHO-OBJ
; RUN: opt -S -mtriple=aarch64-unknown-linux-gnu -passes='global-merge<merge-external;merge-const;max-offset=4095>' %s | FileCheck %s --check-prefix=IR --implicit-check-not=@_MergedGlobals.

; The Cangjie metadata is built from the attributes of each global variable.
; GlobalMerge replaces its members with aliases into an untagged struct, so a
; merged static root silently disappears from the GC root table. Every tagged
; global must keep its own symbol. The two untagged globals used by the same
; function show that the pass still runs and still merges ordinary globals.

@control_a = internal global i64 1, align 8
@control_b = internal global i64 2, align 8
@root_int_a = internal global ptr addrspace(1) null, align 8 #0
@root_int_b = internal global ptr addrspace(1) null, align 8 #0
@root_ext_a = dso_local global ptr addrspace(1) null, align 8 #0
@root_ext_b = dso_local global ptr addrspace(1) null, align 8 #0
@native_a = internal global i64 3, align 8 #1
@native_b = internal global i64 4, align 8 #1
@literal_a = internal global i64 5, align 8 #2
@literal_b = internal global i64 6, align 8 #2
@data_a = internal global i64 7, align 8 #3
@data_b = internal global i64 8, align 8 #3

; ELF-LABEL:  use_all:
; ELF-DAG:    adrp {{x[0-9]+}}, .L_MergedGlobals{{$}}
; ELF-DAG:    adrp {{x[0-9]+}}, root_int_a
; ELF-DAG:    adrp {{x[0-9]+}}, root_int_b
; ELF-DAG:    adrp {{x[0-9]+}}, root_ext_a
; ELF-DAG:    adrp {{x[0-9]+}}, root_ext_b
; ELF:        .Lfunc_end0:
; ELF:        {{^}}root_int_a:
; ELF-NEXT:   .LRef.root_int_a:
; ELF:        {{^}}root_int_b:
; ELF-NEXT:   .LRef.root_int_b:
; ELF:        {{^}}root_ext_a:
; ELF-NEXT:   .LRef.root_ext_a:
; ELF:        {{^}}root_ext_b:
; ELF-NEXT:   .LRef.root_ext_b:
; ELF:        {{^}}native_a:
; ELF:        {{^}}native_b:
; ELF:        {{^}}literal_a:
; ELF:        {{^}}literal_b:
; ELF:        {{^}}data_a:
; ELF:        {{^}}data_b:
; ELF:        {{^}}.L_MergedGlobals:
; ELF-NEXT:   .xword 1
; ELF-NEXT:   .xword 2
; ELF-NEXT:   .size .L_MergedGlobals, 16
; ELF:        control_a = .L_MergedGlobals{{$}}
; ELF:        control_b = .L_MergedGlobals+8
; ELF-NOT:    = .L_MergedGlobals
; ELF:        .section cjmeta_gcroots,"awR",@progbits
; ELF-NEXT:   .xword .LRef.root_int_a
; ELF-NEXT:   .xword .LRef.root_int_b
; ELF-NEXT:   .xword .LRef.root_ext_a
; ELF-NEXT:   .xword .LRef.root_ext_b

; External globals are never merged by default on Mach-O. They are checked
; here because they must stay in the table together with the internal ones.
; MACHO-LABEL: _use_all:
; MACHO-DAG:   adrp {{x[0-9]+}}, __MergedGlobals@PAGE
; MACHO-DAG:   adrp {{x[0-9]+}}, _root_int_a@PAGE
; MACHO-DAG:   adrp {{x[0-9]+}}, _root_int_b@PAGE
; MACHO:       Lfunc_end0:
; MACHO:       {{^}}_root_int_a:
; MACHO-NEXT:  .LRef._root_int_a:
; MACHO:       {{^}}_root_int_b:
; MACHO-NEXT:  .LRef._root_int_b:
; MACHO:       {{^}}_root_ext_a:
; MACHO-NEXT:  .LRef._root_ext_a:
; MACHO:       {{^}}_root_ext_b:
; MACHO-NEXT:  .LRef._root_ext_b:
; MACHO:       {{^}}_native_a:
; MACHO:       {{^}}_native_b:
; MACHO:       {{^}}_literal_a:
; MACHO:       {{^}}_literal_b:
; MACHO:       {{^}}_data_a:
; MACHO:       {{^}}_data_b:
; MACHO:       {{^}}__MergedGlobals:
; MACHO-NEXT:  .quad 1
; MACHO-NEXT:  .quad 2
; MACHO-EMPTY:
; MACHO:       .section __DATA_CONST,__cjgcroots,regular,no_dead_strip
; MACHO-NEXT:  .p2align
; MACHO-NEXT:  .quad .LRef._root_int_a
; MACHO-NEXT:  .quad .LRef._root_int_b
; MACHO-NEXT:  .quad .LRef._root_ext_a
; MACHO-NEXT:  .quad .LRef._root_ext_b

; Zero-initialized roots live in a zerofill section. The labels used by the
; root table must be defined there and not left as undefined symbols.
; MACHO-OBJ-DAG: __DATA,__bss .LRef._root_int_a
; MACHO-OBJ-DAG: __DATA,__bss .LRef._root_int_b
; MACHO-OBJ-DAG: __DATA,__common .LRef._root_ext_a
; MACHO-OBJ-DAG: __DATA,__common .LRef._root_ext_b

; IR-DAG: @root_int_a = internal global ptr addrspace(1) null
; IR-DAG: @root_int_b = internal global ptr addrspace(1) null
; IR-DAG: @root_ext_a = dso_local global ptr addrspace(1) null
; IR-DAG: @root_ext_b = dso_local global ptr addrspace(1) null
; IR-DAG: @native_a = internal global i64 3
; IR-DAG: @native_b = internal global i64 4
; IR-DAG: @literal_a = internal global i64 5
; IR-DAG: @literal_b = internal global i64 6
; IR-DAG: @data_a = internal global i64 7
; IR-DAG: @data_b = internal global i64 8
; IR-DAG: @_MergedGlobals = private global <{ i64, i64 }> <{ i64 1, i64 2 }>
; IR-DAG: @control_a = internal alias i64, ptr @_MergedGlobals
; IR-DAG: @control_b = internal alias i64, getelementptr inbounds (<{ i64, i64 }>, ptr @_MergedGlobals, i32 0, i32 1)

define void @use_all(ptr addrspace(1) %ref, i64 %v) minsize optsize gc "cangjie" {
  store i64 %v, ptr @control_a, align 8
  store i64 %v, ptr @control_b, align 8
  store ptr addrspace(1) %ref, ptr @root_int_a, align 8
  store ptr addrspace(1) %ref, ptr @root_int_b, align 8
  store ptr addrspace(1) %ref, ptr @root_ext_a, align 8
  store ptr addrspace(1) %ref, ptr @root_ext_b, align 8
  store i64 %v, ptr @native_a, align 8
  store i64 %v, ptr @native_b, align 8
  store i64 %v, ptr @literal_a, align 8
  store i64 %v, ptr @literal_b, align 8
  store i64 %v, ptr @data_a, align 8
  store i64 %v, ptr @data_b, align 8
  ret void
}

attributes #0 = { "CJGlobalValue" }
attributes #1 = { "cj-native" }
attributes #2 = { "cjstring_literal" }
attributes #3 = { "cjstring_data" }

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"pkgA"}

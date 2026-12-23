; RUN: llc -mtriple=wasm32-unknown-wasi -O2 -filetype=obj %s -o %t.o
; RUN: llvm-objdump -r %t.o | FileCheck %s --check-prefix=RELOC
; RUN: llvm-objdump -t %t.o | FileCheck %s --check-prefix=SYM

; Cangjie read-only metadata globals are Wasm data segments, not custom metadata
; sections. References to them from other data segments must therefore use
; R_WASM_MEMORY_ADDR_I32 instead of failing in WasmObjectWriter with "relocations
; for function or section offsets are only supported in metadata sections".
; OuterTypeExtensions globals are emitted as ordinary data and are covered here
; to keep the three kinds consistent.

@gctib_bitmap = internal global [2 x i64] [i64 1, i64 2] #0
@static_generic_ti = internal global [2 x i32] [i32 3, i32 4] #1
@outer_type_ext = internal global [2 x i32] [i32 5, i32 6] #2

@typeinfo_entry = global [3 x ptr] [ptr @gctib_bitmap, ptr @static_generic_ti, ptr @outer_type_ext], section "cjmetadata_typeinfo" #3

; The bitmap of a struct write barrier is a CFileGCTib global that is created
; during code generation and only referenced from code.
%record = type { i32, ptr addrspace(1), ptr addrspace(1) }

declare void @llvm.cj.gcwrite.struct.p1.i32(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i32)

define void @write_struct(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr addrspace(1) %src) gc "cangjie" {
entry:
  call void @llvm.cj.gcwrite.struct.p1.i32(ptr addrspace(1) %obj, ptr addrspace(1) %dst, ptr addrspace(1) %src, i32 12), !AggType !0
  ret void
}

; RELOC-LABEL: RELOCATION RECORDS FOR [CODE]:
; RELOC:         R_WASM_MEMORY_ADDR_SLEB .cj.bitmap.06+0
; RELOC-LABEL: RELOCATION RECORDS FOR [DATA]:
; RELOC:         R_WASM_MEMORY_ADDR_I32 gctib_bitmap+0
; RELOC-NEXT:    R_WASM_MEMORY_ADDR_I32 static_generic_ti+0
; RELOC-NEXT:    R_WASM_MEMORY_ADDR_I32 outer_type_ext+0

; SYM-DAG: O DATA {{0*}}8 .hidden .cj.bitmap.06
; SYM-DAG: O DATA {{0*}}10 gctib_bitmap
; SYM-DAG: O DATA {{0*}}8 static_generic_ti
; SYM-DAG: O DATA {{0*}}8 outer_type_ext
; SYM-DAG: O DATA {{0*}}c typeinfo_entry

attributes #0 = { "CFileGCTib" }
attributes #1 = { "CFileStaticGenericTI" }
attributes #2 = { "OuterTypeExtensions" }
attributes #3 = { "CFileKlass" }

!0 = !{%record undef}

; RUN: llc -mtriple=wasm32-unknown-wasi -filetype=obj %s -o %t.o
; RUN: llvm-objdump -r %t.o | FileCheck %s

; Verify that Cangjie read-only metadata globals (e.g. CFileGCTib,
; CFileStaticGenericTI) are treated as Wasm data segments rather than custom
; metadata sections, so references to them from other data segments emit
; R_WASM_MEMORY_ADDR_I32 instead of failing in WasmObjectWriter with
; "relocations for function or section offsets are only supported in metadata sections".

@gctib_bitmap = internal global [2 x i64] [i64 1, i64 2] #0
@typeinfo_entry = global ptr @gctib_bitmap, section "cjmetadata_typeinfo" #1

attributes #0 = { "CFileGCTib" }
attributes #1 = { "CFileKlass" }

; CHECK: R_WASM_MEMORY_ADDR_I32 gctib_bitmap

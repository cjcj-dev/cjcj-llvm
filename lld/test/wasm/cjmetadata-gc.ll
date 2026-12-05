; RUN: llc -filetype=obj %s -o %t.o
; RUN: wasm-ld --gc-sections --print-gc-sections --no-entry --global-base=2048 --export=get_start --export=get_stop --export=get_missing %t.o -o %t.wasm > %t.gc
; RUN: FileCheck %s --check-prefix=GC < %t.gc
; RUN: llvm-objdump -d --no-show-raw-insn %t.wasm | FileCheck %s --check-prefix=ASM
; RUN: obj2yaml %t.wasm | FileCheck %s --check-prefix=DATA
; RUN: wasm-ld --no-entry --gc-sections %t.o -o %t.noexports.wasm
; RUN: obj2yaml %t.noexports.wasm | FileCheck %s --check-prefix=DATA

target triple = "wasm32-unknown-unknown"

; Only the runtime's section scan reaches this table and its function pointer.
@roots = hidden constant { void ()*, i32 } { void ()* @visitor, i32 2 }, section "cjmetadata_gcroots", align 8
@unrelated = hidden constant i32 42, section "cjmetadatax", align 4

@__start_cjmetadata_gcroots = external global i8
@__stop_cjmetadata_gcroots = external global i8
@__start_cjmetadata_missing = extern_weak global i8

define internal void @visitor() {
  ret void
}

define i8* @get_start() {
  ret i8* @__start_cjmetadata_gcroots
}

define i8* @get_stop() {
  ret i8* @__stop_cjmetadata_gcroots
}

define i8* @get_missing() {
  ret i8* @__start_cjmetadata_missing
}

; GC: removing unused section {{.*}}(cjmetadatax)
; ASM-LABEL: <visitor>:
; ASM-LABEL: <get_start>:
; ASM: i32.const 2048
; ASM-LABEL: <get_stop>:
; ASM: i32.const 2056
; ASM-LABEL: <get_missing>:
; ASM: i32.const 0
; DATA: Type:            DATA
; DATA: Content:         '0100000002000000'

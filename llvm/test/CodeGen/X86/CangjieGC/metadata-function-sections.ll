; REQUIRES: x86-registered-target, aarch64-registered-target
; Verify that under ELF -function-sections, per-function unique cjmeta_methodinfo,
; cjmeta_stackmap, and cjmeta_stringpool sections are emitted with C-identifier
; names and read-only SHF_ALLOC flags so linker --gc-sections can discard dead
; metadata while still synthesizing native __start_cjmeta_* / __stop_cjmeta_*
; bounds with zero linker script.
;
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu < %s | FileCheck %s --check-prefix=MONO
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -function-sections < %s | FileCheck %s --check-prefix=SPLIT
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -function-sections < %s | FileCheck %s --check-prefix=SPLIT
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -function-sections -filetype=obj < %s -o %t.x86.o
; RUN: llvm-readelf -S -W %t.x86.o | FileCheck %s --check-prefix=SECTIONS
; RUN: llvm-objdump -r %t.x86.o | FileCheck %s --check-prefix=RELOCS
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -function-sections -filetype=obj < %s -o %t.a64.o
; RUN: llvm-readelf -S -W %t.a64.o | FileCheck %s --check-prefix=SECTIONS

$comdat_fn = comdat any

define void @live_fn() gc "cangjie" {
entry:
  ret void
}

define void @dead_fn() gc "cangjie" {
entry:
  ret void
}

define void @init_fn() #0 gc "cangjie" {
entry:
  ret void
}

define linkonce_odr void @comdat_fn() comdat($comdat_fn) gc "cangjie" {
entry:
  ret void
}

attributes #0 = { "cjinit" }

; Default (no -function-sections): monolithic read-only C-identifier sections.
; MONO-DAG: .section cjmeta_stackmap,"a",@progbits
; MONO-DAG: .section cjmeta_methodinfo,"a",@progbits
; MONO-DAG: .section cjmeta_stringpool,"a",@progbits
; MONO-NOT: .section cjmeta_methodinfo,"a",@progbits,unique,
; MONO-NOT: .section cjmeta_stackmap,"a",@progbits,unique,
; MONO-NOT: .section cjmeta_stringpool,"a",@progbits,unique,

; Under -function-sections: each function gets its own unique stackmap and
; methodinfo section under the exact C-identifier name, COMDAT functions keep
; SHF_GROUP, and stringpool entries get per-entry unique sections.
; SPLIT-NOT: .cjmetadata.
; SPLIT-DAG: .section cjmeta_stackmap,"a",@progbits,unique,1
; SPLIT-DAG: .section cjmeta_stackmap,"a",@progbits,unique,2
; SPLIT-DAG: .section cjmeta_stackmap,"a",@progbits,unique,3
; SPLIT-DAG: .section cjmeta_stackmap,"aG",@progbits,comdat_fn,comdat,unique,4
; SPLIT-DAG: .section cjmeta_methodinfo,"a",@progbits,unique,1
; SPLIT-DAG: .Lmethod_desc.live_fn:
; SPLIT-DAG: .section cjmeta_methodinfo,"a",@progbits,unique,2
; SPLIT-DAG: .section cjmeta_methodinfo,"a",@progbits,unique,3
; SPLIT-DAG: .section cjmeta_methodinfo,"aG",@progbits,comdat_fn,comdat,unique,4
; SPLIT-DAG: .section cjmeta_stringpool,"a",@progbits,unique,

; Verify ELF object section table for both x86_64 and aarch64:
; pure RO (A, not WA) and COMDAT RO+group (AG, not WAG).
; SECTIONS-NOT: .cjmetadata.
; SECTIONS-DAG: cjmeta_stackmap PROGBITS {{.*}} A  0   0  1
; SECTIONS-DAG: cjmeta_stackmap PROGBITS {{.*}} AG  0   0  1
; SECTIONS-DAG: cjmeta_methodinfo PROGBITS {{.*}} A  0   0  4
; SECTIONS-DAG: cjmeta_methodinfo PROGBITS {{.*}} AG  0   0  4
; SECTIONS-DAG: cjmeta_stringpool PROGBITS {{.*}} A  0   0  1
; SECTIONS-DAG: cjmeta_stringpooldict PROGBITS {{.*}} A  0   0  8
; SECTIONS-DAG: cjmeta_gcflags PROGBITS {{.*}} AR  0   0  1

; Verify relocation chain: .text.live_fn -> cjmeta_methodinfo -> cjmeta_stackmap + cjmeta_stringpool + cjmeta_stringpooldict.
; RELOCS-LABEL: RELOCATION RECORDS FOR [.text.live_fn]:
; RELOCS: R_X86_64_PC32 cjmeta_methodinfo
; RELOCS-LABEL: RELOCATION RECORDS FOR [cjmeta_methodinfo]:
; RELOCS: R_X86_64_PC32 cjmeta_stackmap
; RELOCS: R_X86_64_PC32 cjmeta_stringpool
; RELOCS: R_X86_64_PC32 cjmeta_stringpooldict

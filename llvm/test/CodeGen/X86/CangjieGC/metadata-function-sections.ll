; REQUIRES: x86-registered-target, aarch64-registered-target
; Verify that under ELF -function-sections, per-function .cjmetadata.methodinfo.*,
; .cjmetadata.stackmap.*, and .cjmetadata.stringpool.* sections are emitted so
; linker --gc-sections can discard metadata for dead functions while preserving
; COMDAT SHF_GROUP membership and default monolithic behavior without -function-sections.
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

; Default (no -function-sections): monolithic sections remain unchanged.
; MONO-DAG: .section .cjmetadata.stackmap,"aw",@progbits
; MONO-DAG: .section .cjmetadata.methodinfo,"aw",@progbits
; MONO-DAG: .section .cjmetadata.stringpool,"aw",@progbits
; MONO-NOT: .section .cjmetadata.methodinfo.live_fn
; MONO-NOT: .section .cjmetadata.stackmap.live_fn
; MONO-NOT: .section .cjmetadata.stringpool.0

; Under -function-sections: each function gets its own stackmap and methodinfo section,
; COMDAT functions keep SHF_GROUP, and stringpool entries get per-entry sections.
; SPLIT-NOT: .section .cjmetadata.methodinfo,"aw",@progbits
; SPLIT-NOT: .section .cjmetadata.stackmap,"aw",@progbits
; SPLIT-NOT: .section .cjmetadata.stringpool,"aw",@progbits
; SPLIT-DAG: .section .cjmetadata.stackmap.live_fn,"aw",@progbits
; SPLIT-DAG: .section .cjmetadata.stackmap.dead_fn,"aw",@progbits
; SPLIT-DAG: .section .cjmetadata.stackmap.init_fn,"aw",@progbits
; SPLIT-DAG: .section .cjmetadata.stackmap.comdat_fn,"aGw",@progbits,comdat_fn,comdat
; SPLIT-DAG: .section .cjmetadata.methodinfo.live_fn,"aw",@progbits
; SPLIT-DAG: .Lmethod_desc.live_fn:
; SPLIT-DAG: .section .cjmetadata.methodinfo.dead_fn,"aw",@progbits
; SPLIT-DAG: .section .cjmetadata.methodinfo.init_fn,"aw",@progbits
; SPLIT-DAG: .section .cjmetadata.methodinfo.comdat_fn,"aGw",@progbits,comdat_fn,comdat
; SPLIT-DAG: .section .cjmetadata.stringpool.0,"aw",@progbits

; Verify ELF object section table for both x86_64 and aarch64.
; SECTIONS-DAG: .cjmetadata.stackmap.live_fn PROGBITS {{.*}} WA
; SECTIONS-DAG: .cjmetadata.stackmap.dead_fn PROGBITS {{.*}} WA
; SECTIONS-DAG: .cjmetadata.stackmap.init_fn PROGBITS {{.*}} WA
; SECTIONS-DAG: .cjmetadata.stackmap.comdat_fn PROGBITS {{.*}} WAG
; SECTIONS-DAG: .cjmetadata.methodinfo.live_fn PROGBITS {{.*}} WA {{.*}} 4
; SECTIONS-DAG: .cjmetadata.methodinfo.dead_fn PROGBITS {{.*}} WA {{.*}} 4
; SECTIONS-DAG: .cjmetadata.methodinfo.init_fn PROGBITS {{.*}} WA {{.*}} 4
; SECTIONS-DAG: .cjmetadata.methodinfo.comdat_fn PROGBITS {{.*}} WAG {{.*}} 4
; SECTIONS-DAG: .cjmetadata.stringpool.0 PROGBITS {{.*}} WA {{.*}} 1

; Verify relocation chain: .text.live_fn -> .cjmetadata.methodinfo.live_fn -> stackmap + stringpool.
; RELOCS-LABEL: RELOCATION RECORDS FOR [.text.live_fn]:
; RELOCS: R_X86_64_PC32 .cjmetadata.methodinfo.live_fn
; RELOCS-LABEL: RELOCATION RECORDS FOR [.cjmetadata.methodinfo.live_fn]:
; RELOCS: R_X86_64_PC32 .cjmetadata.stackmap.live_fn
; RELOCS: R_X86_64_PC32 .cjmetadata.stringpool.
; RELOCS: R_X86_64_PC32 .cjmetadata.stringpooldict

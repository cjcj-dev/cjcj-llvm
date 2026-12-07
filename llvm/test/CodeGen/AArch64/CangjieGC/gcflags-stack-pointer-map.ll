; REQUIRES: aarch64-registered-target, x86-registered-target
; RUN: llc --cangjie-pipeline -mtriple=aarch64-apple-darwin -cj-stack-grow=false -filetype=obj < %s -o %t.arm64.o
; RUN: llvm-objdump -s -j __cjstackmap %t.arm64.o | FileCheck %s --check-prefix=MAP
; RUN: llvm-objdump -s -j __cjgcflags %t.arm64.o | FileCheck %s --check-prefixes=MACH,OFF
; RUN: llc --cangjie-pipeline -mtriple=x86_64-apple-darwin -cj-stack-grow=false -filetype=obj < %s -o %t.x64.o
; RUN: llvm-objdump -s -j __cjgcflags %t.x64.o | FileCheck %s --check-prefixes=MACH,OFF
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -cj-stack-grow=true -filetype=obj < %s -o %t.elf-on.o
; RUN: llvm-objdump -s -j .cjmetadata.gcflags %t.elf-on.o | FileCheck %s --check-prefixes=ELF,ON
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -cj-stack-grow=false -filetype=obj < %s -o %t.elf-off.o
; RUN: llvm-objdump -s -j .cjmetadata.gcflags %t.elf-off.o | FileCheck %s --check-prefixes=ELF,OFF
; RUN: llc --cangjie-pipeline -mtriple=x86_64-pc-windows-gnu -cj-stack-grow=true -filetype=obj < %s -o %t.coff.o
; RUN: llvm-objdump -s -j .cjgcflg %t.coff.o | FileCheck %s --check-prefixes=COFF,ON

; The low nibble comes first. The prologue and row count are 0,0,0,1.
; The six width varints are 2,1,1,1,2,1, followed by padding 4.
; The return-poll row follows immediately: four PC bytes and the packed
; indices 01 (register root 1, all other indices 0).
; MAP: Contents of section __CJ_METADATA,__cjstackmap:
; MAP-NEXT: {{[0-9a-f]+}} 00101211 1204{{([0-9a-f]{4})}} {{([0-9a-f]{4})}}01{{([0-9a-f]{2})}}

; MACH: Contents of section __CJ_METADATA,__cjgcflags:
; ELF: Contents of section .cjmetadata.gcflags:
; COFF: Contents of section .cjgcflg:
; OFF-NEXT: {{[0-9a-f]+}} 01010101 434a4253 01000000 01000000
; ON-NEXT: {{[0-9a-f]+}} 01010102 434a4253 01000000 01000000

define i8 addrspace(1)* @ref_ret(i8 addrspace(1)* %p) gc "cangjie" {
  ret i8 addrspace(1)* %p
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"gcflags_stack_pointer_map"}

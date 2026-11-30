; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: split-file %s %t
;
; Fixed shift = 16 + fail-closed ABI seal @g_cjFixedLoadShift16 pinned in @llvm.used (default ON):
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %t/barriers.ll 2>&1 | FileCheck %s --check-prefix=IR-FIXED --implicit-check-not=g_cjLoadShift
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -verify-machineinstrs -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %t/barriers.ll 2>&1 | FileCheck %s --check-prefix=IR-FIXED --implicit-check-not=g_cjLoadShift
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -relocation-model=pic -data-sections -verify-machineinstrs -o - < %t/barriers.ll | FileCheck %s --check-prefix=X86-ASM --implicit-check-not=g_cjLoadShift
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -data-sections -verify-machineinstrs -o - < %t/barriers.ll | FileCheck %s --check-prefix=A64-ASM --implicit-check-not=g_cjLoadShift
; RUN: llc --cangjie-pipeline -mtriple=x86_64-apple-macosx11.0 -relocation-model=pic -o - < %t/barriers.ll | FileCheck %s --check-prefix=MACHO-ASM --implicit-check-not=g_cjLoadShift
; MSVC COFF emits .drectve /INCLUDE:g_cjFixedLoadShift16; MinGW (the project's Windows target) emits the external relocation in .o without MSVC /INCLUDE.
; RUN: llc --cangjie-pipeline -mtriple=x86_64-pc-windows-msvc -o - < %t/barriers.ll | FileCheck %s --check-prefix=COFF-MSVC-ASM --implicit-check-not=g_cjLoadShift
; RUN: llc --cangjie-pipeline -mtriple=x86_64-w64-windows-gnu -o - < %t/barriers.ll | FileCheck %s --check-prefix=MINGW-ASM --implicit-check-not=g_cjLoadShift
;
; Object-level undefined symbol + relocation across ELF, Mach-O, MSVC COFF, and MinGW COFF:
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -relocation-model=pic -data-sections -filetype=obj < %t/barriers.ll -o %t/x86_elf.o
; RUN: llvm-nm %t/x86_elf.o | FileCheck %s --check-prefix=NM-ELF
; RUN: llvm-objdump -r %t/x86_elf.o | FileCheck %s --check-prefix=RELOC-ELF
; RUN: llvm-readelf -S %t/x86_elf.o | FileCheck %s --check-prefix=RETAIN-ELF
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -relocation-model=pic -data-sections -filetype=obj < %t/barriers.ll -o %t/a64_elf.o
; RUN: llvm-nm %t/a64_elf.o | FileCheck %s --check-prefix=NM-ELF
; RUN: llc --cangjie-pipeline -mtriple=x86_64-apple-macosx11.0 -relocation-model=pic -filetype=obj < %t/barriers.ll -o %t/x86_macho.o
; RUN: llvm-nm %t/x86_macho.o | FileCheck %s --check-prefix=NM-MACHO
; RUN: llc --cangjie-pipeline -mtriple=aarch64-apple-macosx11.0 -relocation-model=pic -filetype=obj < %t/barriers.ll -o %t/a64_macho.o
; RUN: llvm-nm %t/a64_macho.o | FileCheck %s --check-prefix=NM-MACHO
; RUN: llc --cangjie-pipeline -mtriple=x86_64-pc-windows-msvc -filetype=obj < %t/barriers.ll -o %t/x86_coff_msvc.o
; RUN: llvm-nm %t/x86_coff_msvc.o | FileCheck %s --check-prefix=NM-COFF
; RUN: llc --cangjie-pipeline -mtriple=x86_64-w64-windows-gnu -filetype=obj < %t/barriers.ll -o %t/x86_coff_mingw.o
; RUN: llvm-nm %t/x86_coff_mingw.o | FileCheck %s --check-prefix=NM-MINGW
; RUN: llvm-objdump -r %t/x86_coff_mingw.o | FileCheck %s --check-prefix=RELOC-MINGW
;
; Final-link --gc-sections fail-closed two-arm proof (with -data-sections):
; 1) Missing g_cjFixedLoadShift16 -> ld.lld --gc-sections MUST fail closed!
; 2) Paired g_cjFixedLoadShift16 defined -> ld.lld --gc-sections succeeds (rc=0)!
; RUN: llvm-mc -triple=x86_64-unknown-linux-gnu -filetype=obj %t/stubs_no_seal.s -o %t/stubs_no_seal.o
; RUN: llvm-mc -triple=x86_64-unknown-linux-gnu -filetype=obj %t/seal_def.s -o %t/seal_def.o
; RUN: not ld.lld --gc-sections %t/stubs_no_seal.o %t/x86_elf.o -o %t/reject.out 2>&1 | FileCheck %s --check-prefix=LINK-REJECT
; RUN: ld.lld --gc-sections %t/stubs_no_seal.o %t/seal_def.o %t/x86_elf.o -o %t/accept.out
;
; Negative controls: -cj-fixed-load-shift=false, -cangjie-JIT, and no-barrier module MUST NOT emit @g_cjFixedLoadShift16.
; RUN: llc --cangjie-pipeline -cj-fixed-load-shift=false -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %t/barriers.ll 2>&1 | FileCheck %s --check-prefix=IR-DYNAMIC --implicit-check-not=g_cjFixedLoadShift16
; RUN: llc --cangjie-pipeline -cj-fixed-load-shift=false -mtriple=x86_64-unknown-linux-gnu -filetype=obj < %t/barriers.ll -o %t/dyn.o
; RUN: llvm-nm %t/dyn.o | FileCheck %s --check-prefix=NM-NO-SEAL
; RUN: llc --cangjie-pipeline -cangjie-JIT -mtriple=x86_64-unknown-linux-gnu -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %t/barriers.ll 2>&1 | FileCheck %s --check-prefix=NO-SEAL --implicit-check-not=g_cjFixedLoadShift16
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -print-module-scope -print-after=cj-barrier-lowering -o /dev/null < %t/no_barriers.ll 2>&1 | FileCheck %s --check-prefix=NO-SEAL --implicit-check-not=g_cjFixedLoadShift16
;
; ZGC zAddress.hpp: fixed 16-bit metadata shift on 64-bit targets + fail-closed ABI seal.

; IR-FIXED: @g_cjFixedLoadShift16 = external global i32
; IR-FIXED: @__cj.fixed_load_shift_16.abi = internal unnamed_addr constant i32* @g_cjFixedLoadShift16
; IR-FIXED: @llvm.used = appending global {{.*}}@g_cjFixedLoadShift16{{.*}}@__cj.fixed_load_shift_16.abi
; IR-FIXED-LABEL: define i8 addrspace(1)* @read_ref(
; IR-FIXED: gcNoMarked:
; IR-FIXED: %cj.load.address = lshr i64 {{%.*}}, 16
; IR-FIXED-LABEL: define void @write_ref(
; IR-FIXED: storeFinish:
; IR-FIXED: shl i64 %cj.store.new.bits, 16
; IR-FIXED: %cj.store.colored = or i64 {{.*}}, %cj.storegoodmask

; X86-ASM-LABEL: read_ref:
; X86-ASM: shrq $16,
; X86-ASM-LABEL: write_ref:
; X86-ASM: shlq $16,
; X86-ASM: .section .data.rel.ro.__cj.fixed_load_shift_16.abi,"awR",@progbits
; X86-ASM: .quad g_cjFixedLoadShift16

; A64-ASM-LABEL: read_ref:
; A64-ASM: lsr {{x[0-9]+}}, {{x[0-9]+}}, #16
; A64-ASM-LABEL: write_ref:
; A64-ASM: lsl #16
; A64-ASM: .section .data.rel.ro.__cj.fixed_load_shift_16.abi,"awR",@progbits
; A64-ASM: .xword g_cjFixedLoadShift16

; MACHO-ASM: .no_dead_strip _g_cjFixedLoadShift16
; MACHO-ASM: .no_dead_strip ___cj.fixed_load_shift_16.abi

; COFF-MSVC-ASM: .quad g_cjFixedLoadShift16
; COFF-MSVC-ASM: /INCLUDE:g_cjFixedLoadShift16

; MINGW-ASM-LABEL: read_ref:
; MINGW-ASM: shrq $16,
; MINGW-ASM-LABEL: write_ref:
; MINGW-ASM: shlq $16,
; MINGW-ASM: .quad g_cjFixedLoadShift16

; NM-ELF: U g_cjFixedLoadShift16
; RELOC-ELF: g_cjFixedLoadShift16
; RETAIN-ELF: .data.rel.ro.__cj.fixed_load_shift_16.abi PROGBITS {{.*}} WAR
; NM-MACHO: U _g_cjFixedLoadShift16
; NM-COFF: U g_cjFixedLoadShift16
; NM-MINGW: U g_cjFixedLoadShift16
; RELOC-MINGW: g_cjFixedLoadShift16

; LINK-REJECT: undefined symbol: g_cjFixedLoadShift16

; IR-DYNAMIC-LABEL: define i8 addrspace(1)* @read_ref(
; IR-DYNAMIC: %cj.load.shift = load i64, i64* @g_cjLoadShift
; IR-DYNAMIC: %cj.load.address = lshr i64 {{%.*}}, %cj.load.shift
; IR-DYNAMIC-LABEL: define void @write_ref(
; IR-DYNAMIC: %cj.store.shift = load i64, i64* @g_cjLoadShift
; IR-DYNAMIC: shl i64 %cj.store.new.bits, %cj.store.shift

; NM-NO-SEAL-NOT: g_cjFixedLoadShift16
; NM-NO-SEAL: U g_cjLoadShift

; NO-SEAL: define

;--- barriers.ll
define i8 addrspace(1)* @read_ref(i8 addrspace(1)* %obj,
                                  i8 addrspace(1)* addrspace(1)* %field) gc "cangjie" {
entry:
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %obj,
                                                   i8 addrspace(1)* addrspace(1)* %field)
  ret i8 addrspace(1)* %ref
}

define void @write_ref(i8 addrspace(1)* %val, i8 addrspace(1)* %obj,
                       i8 addrspace(1)* addrspace(1)* %field) gc "cangjie" {
entry:
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %val, i8 addrspace(1)* %obj, i8 addrspace(1)* addrspace(1)* %field, i32 1)
  ret void
}

declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"w2_fixed_shift_seal"}

;--- stubs_no_seal.s
.text
.globl _start
_start:
  retq
.globl CJ_MCC_LoadBarrierOnOopFieldPreloaded
CJ_MCC_LoadBarrierOnOopFieldPreloaded:
  retq
.globl CJ_MCC_ReadRefField
CJ_MCC_ReadRefField:
  retq
.globl CJ_MCC_StoreBarrierOnHeapField
CJ_MCC_StoreBarrierOnHeapField:
  retq
.globl CJ_MCC_WriteRefField_Strong
CJ_MCC_WriteRefField_Strong:
  retq
.globl CJ_MCC_HandleReturnSafepoint
CJ_MCC_HandleReturnSafepoint:
  retq
.data
.globl g_cjHeapRangeStart
g_cjHeapRangeStart: .zero 800
.globl g_cjHeapRangeEnd
g_cjHeapRangeEnd: .zero 800
.globl g_cjHeapRangeCount
g_cjHeapRangeCount: .quad 0

;--- seal_def.s
.data
.globl g_cjFixedLoadShift16
g_cjFixedLoadShift16: .long 16

;--- no_barriers.ll
define i64 @plain_add(i64 %a, i64 %b) gc "cangjie" {
entry:
  %c = add i64 %a, %b
  ret i64 %c
}

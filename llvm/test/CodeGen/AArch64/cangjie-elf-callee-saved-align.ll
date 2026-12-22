; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -filetype=obj -verify-machineinstrs %s -o %t.elf.o
; RUN: llc -mtriple=arm64-apple-darwin -O2 -filetype=obj -verify-machineinstrs %s -o %t.macho.o
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -stop-after=prolog-epilog %s -o - | FileCheck %s --check-prefix=ELF
; RUN: llc -mtriple=arm64-apple-darwin -O2 -stop-after=prolog-epilog %s -o - | FileCheck %s --check-prefix=MACHO

; On ELF, x19, LR and FP take 24 bytes. The Cangjie slot and d8 must fit
; in the remaining 24 bytes of the callee-save area without padding.
; ELF: offset: -24, size: 8,
; ELF: callee-saved-register: '$fp'
; ELF: offset: -40, size: 16, alignment: 8,
; ELF: offset: -48, size: 8,
; ELF: callee-saved-register: '$d8'
; ELF: STURXi $x9, $fp, -8

; Mach-O saves LR and FP first, then the method descriptor and startPC.
; MACHO: offset: -32, size: 16, alignment: 16,
; MACHO: STPXi $x10, $x9, $fp, -2

define void @odd_gprs() "frame-pointer"="all" gc "cangjie" {
  %p = alloca i64, align 8
  call void asm sideeffect "", "~{x19},~{d8}"()
  store volatile i64 0, ptr %p, align 8
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

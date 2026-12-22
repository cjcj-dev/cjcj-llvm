; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,ELF
; RUN: llc -mtriple=arm64-apple-darwin -O2 -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,MACHO
; RUN: llc -mtriple=aarch64-pc-windows-msvc -O2 -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,WIN
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -O2 -filetype=obj -verify-machineinstrs %s -o %t.elf.o
; RUN: llc -mtriple=arm64-apple-darwin -O2 -filetype=obj -verify-machineinstrs %s -o %t.macho.o
; RUN: llc -mtriple=aarch64-pc-windows-msvc -O2 -filetype=obj -verify-machineinstrs %s -o %t.win.o
; RUN: llc -mtriple=aarch64-linux-gnu -stop-after=prolog-epilog %s -o %t.mir
; RUN: llc -run-pass=cj-frame-symmetry-verifier %t.mir -o /dev/null
; RUN: sed 's/ADDXri \$sp, 48/ADDXri $sp, 32/' %t.mir > %t.bad.mir
; RUN: not llc -run-pass=cj-frame-symmetry-verifier %t.bad.mir -o /dev/null 2>&1 | FileCheck %s --check-prefix=DELTA
; RUN: sed 's/ADDXri \$sp, 24/ADDXri $sp, 16/' %t.mir > %t.fp.mir
; RUN: not llc -run-pass=cj-frame-symmetry-verifier %t.fp.mir -o /dev/null 2>&1 | FileCheck %s --check-prefix=FP
; RUN: sed 's/LDPXi \$sp, 3/LDPXi $sp, 2/' %t.mir > %t.pair.mir
; RUN: not llc -run-pass=cj-frame-symmetry-verifier %t.pair.mir -o /dev/null 2>&1 | FileCheck %s --check-prefix=PAIR
; FP: Cangjie frame symmetry verification failed in 'odd_gprs': frame pointer is at offset -32, but saved at -24
; PAIR: Cangjie frame symmetry verification failed in 'odd_gprs': callee-saved register FP is restored from offset -32, but saved at -24
; DELTA: Cangjie frame symmetry verification failed in 'odd_gprs': stack pointer is off by -16 bytes at the return in %bb.0

; On ELF, x19, LR, FP and d8 occupy 32 contiguous bytes. Darwin pairs
; the saves. Win64 must account for exactly the saves in its SEH record.
; CHECK:       .globl {{_?}}odd_gprs
; CHECK-NOT:   .long
; CHECK-NOT:   .word
; CHECK-LABEL: odd_gprs:
; ELF:         sub sp, sp, #48
; ELF-NEXT:    str d8, [sp, #16]
; ELF-NEXT:    stp x29, x30, [sp, #24]
; ELF-NEXT:    str x19, [sp, #40]
; ELF-NEXT:    add x29, sp, #24
; MACHO:       sub sp, sp, #64
; MACHO-NEXT:  stp d9, d8, [sp, #16]
; MACHO-NEXT:  stp x20, x19, [sp, #32]
; MACHO-NEXT:  stp x29, x30, [sp, #48]
; MACHO-NEXT:  add x29, sp, #48
; WIN:         .seh_stackalloc 48
; WIN:         .seh_save_fplr 24
; WIN:         add x29, sp, #24
; CHECK-NOT:   adr
; CHECK-NOT:   [x29, #-
; CHECK:       str xzr, [sp, #8]
; ELF:         ldp x29, x30, [sp, #24]
; ELF:         add sp, sp, #48
; MACHO:       ldp x29, x30, [sp, #48]
; MACHO:       add sp, sp, #64
; WIN:         ldp x29, x30, [sp, #24]
; WIN:         add sp, sp, #48
; CHECK:       ret

define void @odd_gprs() "frame-pointer"="all" gc "cangjie" {
  %p = alloca i64, align 8
  call void asm sideeffect "", "~{x19},~{d8}"()
  store volatile i64 0, ptr %p, align 8
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

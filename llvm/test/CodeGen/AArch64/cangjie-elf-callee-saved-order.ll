; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs -cj-verify-frame-symmetry < %s | FileCheck %s --check-prefixes=CHECK,ELF
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs -cj-verify-frame-symmetry < %s | FileCheck %s --check-prefixes=CHECK,MACHO

; The ELF runtime reads callee-save offsets as positive distances from a 16-byte
; aligned x29. d8 below x29 would lose its sign and alias another save.
; Mach-O keeps the saves below x29, with the magnitudes negated by the runtime.
; CHECK-LABEL: {{^_?}}managed:
; ELF:           stp x29, x30, [sp, #-32]!
; ELF-NEXT:      str d8, [sp, #16]
; ELF-NEXT:      str x19, [sp, #24]
; ELF-NEXT:      mov x29, sp
; MACHO:         stp d9, d8, [sp, #-48]!
; MACHO-NEXT:    stp x20, x19, [sp, #16]
; MACHO-NEXT:    stp x29, x30, [sp, #32]
; MACHO-NEXT:    add x29, sp, #32

; Other functions keep the upstream order.
; CHECK-LABEL: {{^_?}}plain:
; ELF:           str d8, [sp, #-32]!
; ELF:           stp x29, x30, [sp, #8]
; ELF:           str x19, [sp, #24]
; ELF:           add x29, sp, #8
; MACHO:         stp d9, d8, [sp, #-48]!

; CHECK-LABEL: stack_map.{{_?}}managed:
; ELF:           x19, x29(fp), x30(lr), d8, offsets(without sign): [24, 0, 8, 16]
; MACHO:         x19, x20, x29(fp), x30(lr), d8, d9, offsets(without sign): [8, 16, 0, 8, 24, 32]

declare void @f()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

define void @managed() gc "cangjie" {
  call void asm sideeffect "", "~{x19},~{d8}"()
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @f, i32 0, i32 0, i32 0, i32 0)
  ret void
}

define void @plain() "frame-pointer"="all" {
  call void asm sideeffect "", "~{x19},~{d8}"()
  call void @f()
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

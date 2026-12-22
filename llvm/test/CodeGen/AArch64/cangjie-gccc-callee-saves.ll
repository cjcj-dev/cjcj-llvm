; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,ELF
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,MACHO
; RUN: llc -mtriple=arm64-apple-darwin -filetype=obj < %s -o /dev/null

; Callers of a cangjiegccc function assume it preserves everything but x9, so
; the function has to save the argument and full vector registers it uses.
; CHECK-LABEL: {{^_?}}leaf:
; ELF:           str q31, [sp, #-80]!
; ELF:           stp q8, q0, [sp, #16]
; ELF:           stp x19, x10, [sp, #48]
; ELF:           stp x8, x0, [sp, #64]
; MACHO:         stp q31, q30, [sp, #-144]!
; MACHO:         stp q9, q8, [sp, #32]
; MACHO:         stp q1, q0, [sp, #64]
; MACHO:         stp x20, x19, [sp, #96]
; MACHO:         stp x10, x8, [sp, #112]
; MACHO:         stp x1, x0, [sp, #128]
; CHECK-NOT:     x9
; CHECK:         ret
define cangjiegccc void @leaf() {
  call void asm sideeffect "", "~{x0},~{x8},~{x9},~{x10},~{x19},~{q0},~{q8},~{q31}"()
  ret void
}

; CHECK-LABEL: {{^_?}}framed:
; ELF:           stp x29, x30, [sp, #-32]!
; ELF:           str x0, [sp, #16]
; ELF:           mov x29, sp
; MACHO:         stp x1, x0, [sp, #-32]!
; MACHO:         stp x29, x30, [sp, #16]
; MACHO:         add x29, sp, #16
; CHECK:         ret
define cangjiegccc void @framed() "frame-pointer"="all" {
  call void asm sideeffect "", "~{x0},~{lr}"()
  ret void
}

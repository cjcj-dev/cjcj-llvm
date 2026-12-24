; RUN: llc -mtriple=aarch64-unknown-linux-gnu -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,ELF,OTHER,GROW -DARG=x9
; RUN: llc -mtriple=aarch64-unknown-linux-gnu -verify-machineinstrs -cj-verify-frame-symmetry -cj-stack-grow=false %s -o - | FileCheck %s --check-prefixes=CHECK,ELF,OTHER,THROW -DARG=x0
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,MACHO,GROW -DARG=x9
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs -cj-verify-frame-symmetry -cj-stack-grow=false %s -o - | FileCheck %s --check-prefixes=CHECK,MACHO,THROW -DARG=x0
; RUN: llc -mtriple=aarch64-pc-windows-msvc -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,WIN,OTHER,GROW -DARG=x9
; RUN: llc -mtriple=aarch64-pc-windows-msvc -verify-machineinstrs -cj-verify-frame-symmetry -cj-stack-grow=false %s -o - | FileCheck %s --check-prefixes=CHECK,WIN,OTHER,THROW -DARG=x0

; Release only locals. The lowest spill must remain at or above the aligned
; call-site SP, including the two pairs below the frame record on Darwin.
; CHECK-LABEL: combined:
; OTHER:       sub sp, sp, #96
; ELF:         stp x29, x30, [sp, #64]
; ELF-NEXT:    str d8, [sp, #80]
; ELF:         add x29, sp, #64
; WIN:         str x19, [sp, #64]
; WIN:         add x29, sp, #72
; MACHO:       sub sp, sp, #112
; MACHO-NEXT:  stp d9, d8, [sp, #64]
; MACHO-NEXT:  stp x20, x19, [sp, #80]
; MACHO-NEXT:  stp x29, x30, [sp, #96]
; MACHO-NEXT:  add x29, sp, #96
; CHECK:       b.gt
; CHECK-NEXT:  add sp, sp, #64
; OTHER-NEXT:  mov [[ARG]], #32
; MACHO-NEXT:  mov [[ARG]], #48
; GROW-NEXT:   bl {{_?}}CJ_MCC_StackGrowStub
; GROW:        sub sp, sp, #64
; THROW-NEXT:  bl {{_?}}CJ_MCC_ThrowStackOverflowError
; THROW-NEXT:  {{.*}}tmp{{[0-9]+}}:
; CHECK-NEXT:  {{.*}}stack.check.end

; The separate local allocation rounds up to 9008 (= 8192 + 816).
; Windows probes and allocates the same 563 16-byte units via __chkstk.
; CHECK-LABEL: split:
; ELF:         stp x29, x30, [sp, #-48]!
; ELF-NEXT:    str d8, [sp, #16]
; MACHO:       stp d9, d8, [sp, #-48]!
; MACHO-NEXT:  stp x20, x19, [sp, #16]
; MACHO-NEXT:  stp x29, x30, [sp, #32]
; WIN:         str x19, [sp, #-48]!
; WIN:         mov x15, #563
; WIN-NEXT:    bl __chkstk
; WIN-NEXT:    sub sp, sp, x15, lsl #4
; ELF:         sub sp, sp, #2, lsl #12
; ELF-NEXT:    sub sp, sp, #816
; MACHO:       sub sp, sp, #2, lsl #12
; MACHO-NEXT:  sub sp, sp, #816
; CHECK:       b.gt
; CHECK-NEXT:  add sp, sp, #2, lsl #12
; CHECK-NEXT:  add sp, sp, #816
; CHECK-NEXT:  mov [[ARG]], #48
; GROW-NEXT:   bl {{_?}}CJ_MCC_StackGrowStub
; GROW:        sub sp, sp, #2, lsl #12
; GROW-NEXT:   sub sp, sp, #816
; THROW-NEXT:  bl {{_?}}CJ_MCC_ThrowStackOverflowError
; THROW-NEXT:  {{.*}}tmp{{[0-9]+}}:
; CHECK-NEXT:  {{.*}}stack.check.end

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare void @callee()

define void @combined() "frame-pointer"="all" gc "cangjie" {
  %p = alloca [64 x i8], align 16
  store volatile i8 0, ptr %p
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  call void asm sideeffect "", "~{x19},~{d8}"()
  %call = call token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 123, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0)
  ret void
}

define void @split() "frame-pointer"="all" gc "cangjie" {
  %p = alloca [9000 x i8], align 16
  store volatile i8 0, ptr %p
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  call void asm sideeffect "", "~{x19},~{d8}"()
  %call = call token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 123, i32 0, ptr elementtype(void ()) @callee, i32 0, i32 0)
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

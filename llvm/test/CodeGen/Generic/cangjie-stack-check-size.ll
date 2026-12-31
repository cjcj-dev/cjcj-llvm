; REQUIRES: aarch64-registered-target, x86-registered-target
; RUN: llc -mtriple=aarch64-linux-gnu -O2 -verify-machineinstrs -cangjie-stack-check-size=64 < %s | FileCheck %s --check-prefixes=CHECK,ARM
; RUN: llc -mtriple=x86_64-linux-gnu -O2 -verify-machineinstrs -cangjie-stack-check-size=64 < %s | FileCheck %s --check-prefixes=CHECK,X86

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare void @leaf() "gc-leaf-function"
declare token @llvm.cj.gc.statepoint(i64, i32, ptr, i32, i32, ...)

; The frame record pushes the total past 64 bytes. Only the locals can be
; released while the stack grows.
define void @with_saves() "frame-pointer"="all" gc "cangjie" {
; CHECK-LABEL: with_saves:
; ARM:         sub sp, sp, #80
; ARM:         stp x29, x30, [sp, #64]
; ARM:         ldr x9, [x28, #40]
; ARM-NEXT:    subs xzr, sp, x9
; ARM-NEXT:    b.hi [[END:.Lstack.check.end[0-9]+]]
; ARM-NEXT:    add sp, sp, #64
; ARM-NEXT:    mov x9, #16
; ARM-NEXT:    bl CJ_MCC_StackGrowStub
; ARM:         sub sp, sp, #64
; ARM-NEXT:  [[END]]:
; X86:         cmpq 40(%r15), %rsp
; X86-NEXT:    jbe .Lstack.overflow
  %buf = alloca [64 x i8], align 16
  call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(
      i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  store volatile i8 1, ptr %buf
  ret void
}

; Both targets can omit the check for a small leaf frame.
define void @small() "frame-pointer"="all" gc "cangjie" {
; CHECK-LABEL: small:
; CHECK-NOT:   stack.check
; CHECK-NOT:   CJ_MCC_StackGrowStub
  call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(
      i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  ret void
}

; A plain call can consume stack even if it cannot trigger GC.
define void @plain_call() "frame-pointer"="all" gc "cangjie" {
; CHECK-LABEL: plain_call:
; ARM:         b.hi .Lstack.check.end
; ARM:         bl leaf
; X86:         jbe .Lstack.overflow
; X86:         callq leaf
  call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(
      i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  call void @leaf()
  ret void
}

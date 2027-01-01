; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs -aarch64-cbz-offset-bits=4 < %s | FileCheck %s --check-prefixes=GROW,RELAX
; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs -cj-stack-grow=false < %s | FileCheck %s --check-prefix=THROW
; RUN: llc -mtriple=aarch64-linux-gnu < %s | llvm-mc -triple=aarch64-linux-gnu -filetype=obj -o %t.o

declare void @CJ_MCC_StackCheck()
declare void @escape(ptr)

; A direct check outside the prologue has no SP adjustment. Pass the entire
; 128 KiB local area plus the 16-byte frame record to the runtime.
define void @large() gc "cangjie" {
; GROW-LABEL: large:
; GROW:       mov x9, #16
; GROW-NEXT:  movk x9, #2, lsl #16
; GROW-NEXT:  bl CJ_MCC_StackGrowStub
; THROW-LABEL: large:
; THROW:       mov x0, #16
; THROW-NEXT:  movk x0, #2, lsl #16
; THROW-NEXT:  bl CJ_MCC_ThrowStackOverflowError
  %buf = alloca [131072 x i8], align 16
  call void @CJ_MCC_StackCheck()
  call void @escape(ptr %buf)
  ret void
}

; Four signed offset bits reach 28 bytes. The five-instruction check makes
; the forward branch span 32 bytes, so it must be relaxed.
define void @branch(i64 %x, ptr %p) gc "cangjie" {
; RELAX-LABEL: branch:
; RELAX:       cbnz x0, [[NEAR:.LBB[0-9_]+]]
; RELAX-NEXT:  b .LBB
; RELAX:       [[NEAR]]:
; RELAX:       ldr x9, [x28, #40]
  %c = icmp eq i64 %x, 0
  br i1 %c, label %far, label %near
near:
  call void @CJ_MCC_StackCheck()
  store volatile i64 1, ptr %p
  ret void
far:
  store volatile i64 2, ptr %p
  store volatile i64 3, ptr %p
  ret void
}

; RUN: llc -O2 -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,SYSV --implicit-check-not=StorePC --implicit-check-not=_epilogue
; RUN: llc -O2 -mtriple=x86_64-unknown-freebsd -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,SYSV --implicit-check-not=StorePC --implicit-check-not=_epilogue
; RUN: llc -O2 -mtriple=x86_64-apple-macosx -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,SYSV --implicit-check-not=StorePC --implicit-check-not=_epilogue
; RUN: llc -O2 -mtriple=x86_64-pc-windows-msvc -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,WIN --implicit-check-not=_epilogue
; RUN: llc -O2 -mtriple=x86_64-w64-mingw32 -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,WIN --implicit-check-not=_epilogue
; RUN: llc -O2 -mtriple=x86_64-apple-macosx -stop-after=prolog-epilog %s -o - | FileCheck %s --check-prefix=MIR --implicit-check-not=PUSHPC64
; MIR: stackSize: 24
; MIR: frame-setup PUSH64r killed $r14
; MIR: frame-setup PUSH64r killed $rbx

; Only the locals fit in the red zone. The minimum frame still includes the
; frame pointer and both callee saves. Neither metadata word occupies a slot.
define void @leaf_two_csrs(ptr %out, i64 %a) nounwind "frame-pointer"="all" gc "cangjie" {
; CHECK:       .globl {{_?}}leaf_two_csrs
; CHECK-NOT:   .long
; CHECK-LABEL: leaf_two_csrs:
; CHECK:       pushq %rbp
; SYSV-NEXT:   movq %rsp, %rbp
; CHECK-NEXT:  pushq %r14
; CHECK-NEXT:  pushq %rbx
; SYSV-NOT:    {{push|pop|%rsp}}
; SYSV:        movq %rsi, -32(%rbp)
; SYSV-NOT:    {{push|pop|%rsp}}
; WIN-NEXT:    subq $16, %rsp
; WIN-NEXT:    leaq 16(%rsp), %rbp
; WIN:         addq $16, %rsp
; CHECK:       popq %rbx
; CHECK-NEXT:  popq %r14
; CHECK-NEXT:  popq %rbp
; CHECK:       retq
  %local = alloca [2 x i64], align 8
  call void asm sideeffect "", "~{rbx},~{r14}"()
  store volatile i64 %a, ptr %local, align 8
  %v = load volatile i64, ptr %local, align 8
  store i64 %v, ptr %out, align 8
  ret void
}

; Reset SP to the actual callee saves, with no gap below the frame record.
define void @dynamic_alloca(ptr %out, i64 %n) nounwind "frame-pointer"="all" gc "cangjie" {
; CHECK-LABEL: dynamic_alloca:
; CHECK:       pushq %rbp
; SYSV-NEXT:   movq %rsp, %rbp
; CHECK-NEXT:  pushq %r14
; CHECK-NEXT:  pushq %rbx
; WIN-NEXT:    movq %rsp, %rbp
; WIN:         movq %rbp, %rsp
; SYSV:        leaq -16(%rbp), %rsp
; CHECK-NEXT:  popq %rbx
; CHECK-NEXT:  popq %r14
; CHECK-NEXT:  popq %rbp
; CHECK:       retq
  %local = alloca i8, i64 %n, align 16
  call void asm sideeffect "", "~{rbx},~{r14}"()
  store volatile i64 %n, ptr %local, align 8
  %v = load volatile i64, ptr %local, align 8
  store i64 %v, ptr %out, align 8
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

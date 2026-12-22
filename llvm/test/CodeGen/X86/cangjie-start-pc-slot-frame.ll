; RUN: llc -O2 -mtriple=x86_64-unknown-linux-gnu < %s | FileCheck %s --check-prefix=ELF
; RUN: llc -O2 -mtriple=x86_64-apple-macosx < %s | FileCheck %s --check-prefix=MACHO
; RUN: llc -O2 -mtriple=x86_64-pc-windows-msvc < %s | FileCheck %s --check-prefix=WIN64
; RUN: llc -O2 -mtriple=x86_64-w64-mingw32 < %s | FileCheck %s --check-prefix=WIN64

; The prologue of a Cangjie function pushes the start PC (and on Mach-O also the
; method descriptor) between the saved frame pointer and the callee saves. The
; red zone cannot absorb these slots, and an epilogue that restores the stack
; pointer from the frame pointer has to skip them. Win64 frames have no such
; slot.

; A leaf function whose locals fit in the red zone: the stack pointer must not
; move between the callee-save pushes and pops.
define void @leaf_two_csrs(ptr %out, i64 %a) nounwind gc "cangjie" {
; ELF-LABEL: leaf_two_csrs:
; ELF:         pushq %rbp
; ELF-NEXT:    movq %rsp, %rbp
; ELF-NEXT:    callq [[PC:.LStorePC[0-9]+]]
; ELF-NEXT:  [[PC]]:
; ELF-NEXT:    pushq %r14
; ELF-NEXT:    pushq %rbx
; ELF-NOT:     {{push|pop|%rsp}}
; ELF:         movq %rsi, -40(%rbp)
; ELF-NOT:     {{push|pop|%rsp}}
; ELF:         popq %rbx
; ELF-NEXT:    popq %r14
; ELF-NEXT:    popq %rax
; ELF-NEXT:    popq %rbp
; ELF-NEXT:  .Lcj_return_pc{{[0-9]+}}:
;
; MACHO-LABEL: _leaf_two_csrs:
; MACHO:         pushq %rbp
; MACHO-NEXT:    movq %rsp, %rbp
; MACHO-NEXT:    callq [[PC:LStorePC[0-9]+]]
; MACHO-NEXT:  [[PC]]:
; MACHO-NEXT:    leaq .Lmethod_desc.test._leaf_two_csrs(%rip), %r10
; MACHO-NEXT:    pushq %r10
; MACHO-NEXT:    pushq %r14
; MACHO-NEXT:    pushq %rbx
; MACHO-NOT:     {{push|pop|%rsp}}
; MACHO:         movq %rsi, -48(%rbp)
; MACHO-NOT:     {{push|pop|%rsp}}
; MACHO:         popq %rbx
; MACHO-NEXT:    popq %r14
; MACHO-NEXT:    addq $16, %rsp
; MACHO-NEXT:    popq %rbp
; MACHO-NEXT:  Lcj_return_pc{{[0-9]+}}:
;
; WIN64-LABEL: leaf_two_csrs:
; WIN64:         pushq %rbp
; WIN64-NEXT:    pushq %r14
; WIN64-NEXT:    pushq %rbx
; WIN64-NEXT:    subq $16, %rsp
; WIN64-NEXT:    leaq 16(%rsp), %rbp
; WIN64-NOT:     {{push|pop|%rsp}}
; WIN64:         addq $16, %rsp
; WIN64-NEXT:    popq %rbx
; WIN64-NEXT:    popq %r14
; WIN64-NEXT:    popq %rbp
; WIN64-NEXT:  .Lcj_return_pc{{[0-9]+}}:
  %local = alloca [2 x i64], align 8
  call void asm sideeffect "", "~{rbx},~{r14}"()
  store volatile i64 %a, ptr %local, align 8
  %v = load volatile i64, ptr %local, align 8
  store i64 %v, ptr %out, align 8
  ret void
}

; The callee saves are below the start PC slot, so the epilogue has to reset the
; stack pointer to -24(%rbp) on ELF and to -32(%rbp) on Mach-O.
define void @dynamic_alloca(ptr %out, i64 %n) nounwind gc "cangjie" {
; ELF-LABEL: dynamic_alloca:
; ELF:         callq [[PC:.LStorePC[0-9]+]]
; ELF-NEXT:  [[PC]]:
; ELF-NEXT:    pushq %r14
; ELF-NEXT:    pushq %rbx
; ELF:         leaq -24(%rbp), %rsp
; ELF-NEXT:  .L_epilogue{{[0-9]+}}:
; ELF-NEXT:    popq %rbx
; ELF-NEXT:    popq %r14
; ELF-NEXT:    popq %rax
; ELF-NEXT:    popq %rbp
; ELF-NEXT:  .Lcj_return_pc{{[0-9]+}}:
;
; MACHO-LABEL: _dynamic_alloca:
; MACHO:         pushq %r10
; MACHO-NEXT:    pushq %r14
; MACHO-NEXT:    pushq %rbx
; MACHO:         leaq -32(%rbp), %rsp
; MACHO-NEXT:  L_epilogue{{[0-9]+}}:
; MACHO-NEXT:    popq %rbx
; MACHO-NEXT:    popq %r14
; MACHO-NEXT:    addq $16, %rsp
; MACHO-NEXT:    popq %rbp
; MACHO-NEXT:  Lcj_return_pc{{[0-9]+}}:
;
; WIN64-LABEL: dynamic_alloca:
; WIN64:         pushq %rbp
; WIN64-NEXT:    pushq %r14
; WIN64-NEXT:    pushq %rbx
; WIN64-NEXT:    movq %rsp, %rbp
; WIN64:         movq %rbp, %rsp
; WIN64-NEXT:  .L_epilogue{{[0-9]+}}:
; WIN64-NEXT:    popq %rbx
; WIN64-NEXT:    popq %r14
; WIN64-NEXT:    popq %rbp
; WIN64-NEXT:  .Lcj_return_pc{{[0-9]+}}:
  %local = alloca i8, i64 %n, align 16
  call void asm sideeffect "", "~{rbx},~{r14}"()
  store volatile i64 %n, ptr %local, align 8
  %v = load volatile i64, ptr %local, align 8
  store i64 %v, ptr %out, align 8
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

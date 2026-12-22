; RUN: llc -mtriple=x86_64-pc-windows-msvc -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,WIN --implicit-check-not=_epilogue
; RUN: llc -mtriple=x86_64-linux-gnu -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,ELF --implicit-check-not=_epilogue
; RUN: llc -mtriple=x86_64-linux-gnu -tailcallopt -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefixes=CHECK,ELF --implicit-check-not=_epilogue

; The GC strategy alone no longer forces an x86 frame pointer.
define void @empty() nounwind gc "cangjie" {
; CHECK-LABEL: empty:
; CHECK-NOT:   %rbp
; CHECK:       retq
  ret void
}

; Saved RBP lies 8 + 304 - 128 bytes above the established frame pointer.
define void @large_frame() "frame-pointer"="all" gc "cangjie" {
; WIN-LABEL: large_frame:
; WIN:       pushq %rbp
; WIN:       pushq %rbx
; WIN:       subq $304, %rsp
; WIN:       leaq 128(%rsp), %rbp
; WIN:       .seh_setframe %rbp, 128
; WIN:       addq $304, %rsp
  %p = alloca [300 x i8], align 8
  call void asm sideeffect "", "~{rbx}"()
  store volatile i8 0, ptr %p
  ret void
}

declare tailcc void @callee(i64, i64, i64, i64, i64, i64, i64, i64)

; The callee pops the outgoing arguments. Any additional SP reload or
; adjustment here would make the pops read the wrong slots.
define void @caller() "frame-pointer"="all" gc "cangjie" {
; CHECK-LABEL: caller:
; CHECK:       pushq %rbx
; ELF:         subq $24, %rsp
; WIN:         subq $72, %rsp
; CHECK:       callq callee
; WIN-NEXT:    nop
; WIN-NEXT:    .seh_startepilogue
; CHECK-NEXT:  popq %rbx
; CHECK-NEXT:  popq %rbp
; CHECK:       retq
  call void asm sideeffect "", "~{rbx}"()
  call tailcc void @callee(i64 1, i64 1, i64 1, i64 1, i64 1, i64 1, i64 1, i64 1)
  ret void
}

; WIN:      .Lstack_map.large_frame:
; WIN-NEXT: #StackSize: 184

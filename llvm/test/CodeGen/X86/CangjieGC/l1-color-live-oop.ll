; REQUIRES: native, x86_64-linux
; RUN: split-file %s %t
; RUN: llc --cangjie-pipeline -verify-machineinstrs -filetype=obj %t/paint.ll -o %t/paint.o
; RUN: llvm-mc -triple=x86_64-unknown-linux-gnu -filetype=obj %t/start.s -o %t/start.o
; RUN: ld -o %t/run %t/start.o %t/paint.o
; RUN: %t/run
; RUN: llc --cangjie-pipeline -cj-fixed-load-shift=false -verify-machineinstrs -filetype=obj %t/paint.ll -o %t/paint.dyn.o
; RUN: llvm-mc -triple=x86_64-unknown-linux-gnu -filetype=obj %t/start_dyn.s -o %t/start_dyn.o
; RUN: ld -o %t/run_dyn %t/start_dyn.o %t/paint.dyn.o
; RUN: %t/run_dyn
;
; Exercise the final allocation of the two-address shift/or, not merely an IR
; ptrtoint. The return value and slot must simultaneously retain distinct bits.
;--- paint.ll
target triple = "x86_64-unknown-linux-gnu"
define i8 addrspace(1)* @paint(i8 addrspace(1)* %raw, i8 addrspace(1)* addrspace(1)* %slot) gc "cangjie" {
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %raw, i8 addrspace(1)* %raw, i8 addrspace(1)* addrspace(1)* %slot, i32 1), !cj.barrier.elided !0
  ret i8 addrspace(1)* %raw
}
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)
!0 = !{}

;--- start.s
.data
.p2align 3
.globl g_cjFixedLoadShift16
g_cjFixedLoadShift16: .long 16
.p2align 3
carrier:
  .zero 48
  .quad -1                       # disarmed return poll
  .zero 40
  .quad gcdata
gcdata:
  .zero 24
  .quad 5                        # store-good
slot: .quad 0

.text
.globl _start
_start:
  leaq carrier(%rip), %r15
  leaq slot(%rip), %rsi
  movl $0x12345, %edi
  callq paint
  movl $1, %edi
  cmpq $0x12345, %rax
  jne exit
  movabsq $0x123450005, %rdx
  cmpq %rdx, slot(%rip)
  jne exit
  xorl %edi, %edi
exit:
  movl $60, %eax
  syscall
.globl CJ_MCC_HandleReturnSafepoint
CJ_MCC_HandleReturnSafepoint:
  ud2

;--- start_dyn.s
.data
.p2align 3
.globl g_cjLoadShift
g_cjLoadShift: .quad 12
carrier:
  .zero 48
  .quad -1                       # disarmed return poll
  .zero 40
  .quad gcdata
gcdata:
  .zero 24
  .quad 5                        # store-good
slot: .quad 0

.text
.globl _start
_start:
  leaq carrier(%rip), %r15
  leaq slot(%rip), %rsi
  movl $0x12345, %edi
  callq paint
  movl $1, %edi
  cmpq $0x12345, %rax
  jne exit
  cmpq $0x12345005, slot(%rip)
  jne exit
  xorl %edi, %edi
exit:
  movl $60, %eax
  syscall
.globl CJ_MCC_HandleReturnSafepoint
CJ_MCC_HandleReturnSafepoint:
  ud2

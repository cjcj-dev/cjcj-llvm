; RUN: split-file %s %t
; RUN: llc -mtriple=x86_64-linux-gnu -O2 -cj-verify-frame-symmetry %t/probe-loop.ll -o - | FileCheck %s --check-prefix=LOOP
; RUN: llc -mtriple=x86_64-linux-gnu -verify-machineinstrs -cj-verify-frame-symmetry -stop-after=cj-frame-symmetry-verifier %t/probe.ll -o %t.mir
; RUN: llc -run-pass=cj-frame-symmetry-verifier %t.mir -o /dev/null
; RUN: sed 's/\$rbx = frame-destroy POP64r implicit-def \$rsp, implicit \$rsp/$rsp = frame-destroy ADD64ri8 $rsp, 8, implicit-def dead $eflags/' %t.mir > %t.missing.mir
; RUN: not llc -run-pass=cj-frame-symmetry-verifier %t.missing.mir -o /dev/null 2>&1 | FileCheck %s --check-prefix=CSR
; RUN: sed 's/rbp = frame-destroy POP64r implicit-def \$rsp, implicit \$rsp/rbp = frame-destroy MOV64rm $rsp, 1, $noreg, 0, $noreg/' %t.mir > %t.delta.mir
; RUN: not llc -run-pass=cj-frame-symmetry-verifier %t.delta.mir -o /dev/null 2>&1 | FileCheck %s --check-prefix=SP

; Dropping the saved value keeps SP balanced, but violates the CSR contract.
; CSR: Cangjie frame symmetry verification failed in 'probe': callee-saved register RBX is saved but not restored in %bb.0
; Loading RBP without popping it restores every CSR, but leaves SP too low.
; SP: Cangjie frame symmetry verification failed in 'probe': stack pointer is off by -8 bytes at the return in %bb.0

;--- probe.ll
define void @probe() "frame-pointer"="all" gc "cangjie" {
  call void asm sideeffect "", "~{rbx}"()
  ret void
}

;--- probe-loop.ll
; The exit can be visited before the backedge makes SP unknown. The first
; iteration's SP is not the value from which the epilogue restores RBX.
; LOOP-LABEL: probe_loop:
; LOOP:       pushq %rbx
; LOOP:       [[PROBE:\.LBB[0-9]+_[0-9]+]]:
; LOOP:       subq $4096, %rsp
; LOOP:       jne [[PROBE]]
; LOOP:       popq %rbx
; LOOP:       retq
define void @probe_loop() "frame-pointer"="all" "probe-stack"="inline-asm" gc "cangjie" {
  %p = alloca [65536 x i8], align 16
  call void asm sideeffect "", "r,~{rbx}"(ptr %p)
  ret void
}

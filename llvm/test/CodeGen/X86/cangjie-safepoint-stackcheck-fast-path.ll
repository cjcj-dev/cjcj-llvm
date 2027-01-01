; RUN: llc -cangjie-stack-check-size=0 -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,ELF
; RUN: llc -cangjie-stack-check-size=0 -mtriple=x86_64-apple-darwin -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,MACHO
; RUN: llc -cangjie-stack-check-size=0 -mtriple=x86_64-w64-mingw32 -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,WIN
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -cj-safepoint-outline -verify-machineinstrs < %s | FileCheck %s --check-prefix=OUTLINE
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -code-model=large -cj-safepoint-outline -verify-machineinstrs < %s | FileCheck %s --check-prefixes=LARGE,OUTLINE
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -code-model=large -relocation-model=pic -verify-machineinstrs < %s | FileCheck %s --check-prefix=PIC
; RUN: llc -cangjie-stack-check-size=0 -mtriple=x86_64-unknown-linux-gnu -filetype=obj < %s | llvm-objdump -d - | FileCheck %s --check-prefix=OBJ
; RUN: llc -cangjie-stack-check-size=0 -mtriple=x86_64-apple-darwin -filetype=obj < %s | llvm-objdump -d - | FileCheck %s --check-prefix=OBJ
; RUN: llc -cangjie-stack-check-size=0 -mtriple=x86_64-w64-mingw32 -filetype=obj < %s | llvm-objdump -d - | FileCheck %s --check-prefix=OBJ

; Stack check compares RSP directly against the TLS protect address without
; loading into RAX. Inline safepoint polls test bit 0 directly in memory with
; testb and invoke CJ_MCC_HandleSafepoint.CJStubGV via direct memory callq.

@CJ_MCC_HandleSafepoint.CJStubGV = internal global ptr @CJ_MCC_HandleSafepoint

declare void @CJ_MCC_StackCheck() "cj-stack-check"
declare void @CJ_MCC_HandleSafepoint() "gc-safepoint"
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)

; CHECK-LABEL: {{^_?}}stack_and_poll:
; ELF-NOT:       movq {{.*}}(%r15), %rax
; MACHO-NOT:     movq {{.*}}(%r15), %rax
; ELF:           cmpq 40(%r15), %rsp
; ELF-NEXT:      jbe {{.*}}stack.overflow
; MACHO:         cmpq 40(%r15), %rsp
; MACHO-NEXT:    jbe {{.*}}stack.overflow
; WIN:           cmpq {{.*}}(%r15), %rsp
; WIN-NEXT:      jbe {{.*}}stack.overflow
; CHECK-NOT:     movq {{.*}}(%r15), %rax
; CHECK-NOT:     testq $1, %rax
; ELF:           testb $1, 48(%r15)
; MACHO:         testb $1, 48(%r15)
; WIN:           testb $1, {{.*}}(%r15)
; CHECK-NEXT:    jne [[SLOW:.*tmp[0-9]+]]
; CHECK:       [[SLOW]]:
; CHECK-NOT:     movq {{.*}}CJ_MCC_HandleSafepoint.CJStubGV
; ELF-NEXT:      callq *CJ_MCC_HandleSafepoint.CJStubGV(%rip)
; MACHO-NEXT:    callq *_CJ_MCC_HandleSafepoint.CJStubGV(%rip)
; WIN-NEXT:      callq *CJ_MCC_HandleSafepoint.CJStubGV(%rip)
; CHECK-NEXT:  {{.*tmp[0-9]+}}:
; CHECK-NEXT:    jmp

; LARGE-LABEL: address:
; LARGE:         movabsq $CJ_MCC_HandleSafepoint, %rax
; OUTLINE-LABEL: .LCJ_Safepoint_Stub:
; OUTLINE-NOT:     testq
; OUTLINE:         testb $1, 48(%r15)
; OUTLINE-NEXT:    jne
; OUTLINE-NEXT:    retq

; An inline poll uses the stub slot on the slow path only. Loading the
; runtime function address through the GOT before the poll is incorrect.
; PIC-LABEL: stack_and_poll:
; PIC-NOT:     _GLOBAL_OFFSET_TABLE_
; PIC:         testb $1, 48(%r15)
; PIC:         callq *CJ_MCC_HandleSafepoint.CJStubGV(%rip)

; OBJ-LABEL: <{{_?}}stack_and_poll>:
; OBJ:         cmpq {{.*}}(%r15), %rsp
; OBJ:         testb $0x1, {{.*}}(%r15)
; OBJ:         callq *{{.*}}(%rip)

define void @stack_and_poll() gc "cangjie" {
entry:
  %sc = call cangjiegccc token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 5, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  %sp = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 3, i32 0, ptr elementtype(void ()) @CJ_MCC_HandleSafepoint, i32 0, i32 0, i32 0, i32 0)
  ret void
}

; Unlike a poll, a real address use must materialize the handler.
define ptr @address() {
  ret ptr @CJ_MCC_HandleSafepoint
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

; RUN: llc -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,SYSV
; RUN: llc -mtriple=x86_64-apple-darwin -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,SYSV
; RUN: llc -mtriple=x86_64-w64-mingw32 -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,WIN

; The new TLAB top is compared with the end in memory. The slow path keeps its
; call and return address.

; CHECK-LABEL: {{^_?}}new_object:
; SYSV:          movq (%r15), %rdx
; SYSV-NEXT:     movq (%rdx), %rax
; SYSV-NEXT:     leaq (%rax,%rsi), %r8
; SYSV-NEXT:     cmpq 8(%rdx), %r8
; WIN:           movq {{.*}}(%r15), %r9
; WIN-NEXT:      movq (%r9), %rax
; WIN-NEXT:      leaq (%rax,%rdx), %r8
; WIN-NEXT:      cmpq 8(%r9), %r8
; CHECK-NEXT:    jg [[SLOW:.*NewObjectSlowPath0]]
; SYSV-NEXT:     movq %rdi, (%rax)
; SYSV-NEXT:     movq %r8, (%rdx)
; WIN-NEXT:      movq %rcx, (%rax)
; WIN-NEXT:      movq %r8, (%r9)
; CHECK-NEXT:    jmp [[FIN:.*NewObjectFinish0]]
; CHECK-NEXT:  [[SLOW]]:
; CHECK-NEXT:    callq {{_?}}CJ_MCC_NewObject{{(@PLT)?$}}
; CHECK-NEXT:  [[FIN]]:

; CHECK-LABEL: {{^_?}}new_array:
; CHECK:         movq {{.*}}(%r15), %r9
; CHECK-NEXT:    movq (%r9), %rax
; SYSV-NEXT:     leaq (%rax,%rdx), %r8
; SYSV-NEXT:     cmpq 8(%r9), %r8
; WIN-NEXT:      leaq (%rax,%r8), %r11
; WIN-NEXT:      cmpq 8(%r9), %r11
; CHECK-NEXT:    jg [[SLOW:.*NewArraySlowPath0]]
; SYSV-NEXT:     movq %rdi, (%rax)
; SYSV-NEXT:     movq %rsi, 8(%rax)
; SYSV-NEXT:     movq %r8, (%r9)
; WIN-NEXT:      movq %rcx, (%rax)
; WIN-NEXT:      movq %rdx, 8(%rax)
; WIN-NEXT:      movq %r11, (%r9)
; CHECK-NEXT:    jmp [[FIN:.*NewArrayFin0]]
; CHECK-NEXT:  [[SLOW]]:
; CHECK-NEXT:    callq {{_?}}CJ_MCC_NewArray{{(@PLT)?$}}
; CHECK-NEXT:  [[FIN]]:

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare ptr addrspace(1) @CJ_MCC_NewArray(ptr, i64, i64)
declare token @llvm.cj.gc.statepoint(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare token @llvm.experimental.gc.statepoint.p0(i64 immarg, i32 immarg, ptr, i32 immarg, i32 immarg, ...)
declare ptr addrspace(1) @llvm.experimental.gc.result.p1(token)

define ptr addrspace(1) @new_object(ptr %ti) gc "cangjie" {
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i32)) @CJ_MCC_NewObject, i32 2, i32 0, ptr %ti, i32 24, i32 0, i32 0)
  %r = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %t)
  ret ptr addrspace(1) %r
}

define ptr addrspace(1) @new_array(ptr %ti, i64 %len, i64 %size) gc "cangjie" {
  %t = call token (i64, i32, ptr, i32, i32, ...) @llvm.cj.gc.statepoint(i64 6, i32 0, ptr elementtype(ptr addrspace(1) (ptr, i64, i64)) @CJ_MCC_NewArray, i32 3, i32 0, ptr %ti, i64 %len, i64 %size)
  %r = call ptr addrspace(1) @llvm.experimental.gc.result.p1(token %t)
  ret ptr addrspace(1) %r
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}

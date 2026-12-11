; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -verify-machineinstrs %s -o - | FileCheck %s
; CHECK-LABEL: scalar_leaf:
; CHECK-NOT: cmpq 48(%r15), %rsp
; CHECK: retq
define i64 @scalar_leaf(i64 %x) gc "cangjie" {
  %sum = add i64 %x, 1
  ret i64 %sum
}

; The return register is a root after the callee frame has been removed.
; CHECK-LABEL: return_ref:
; CHECK: cmpq 48(%r15), %rsp
define ptr addrspace(1) @return_ref(ptr addrspace(1) %p) gc "cangjie" {
  ret ptr addrspace(1) %p
}

; CHECK-LABEL: non_leaf:
; CHECK: cmpq 48(%r15), %rsp
define i64 @non_leaf() gc "cangjie" {
  %v = call i64 @other()
  ret i64 %v
}

; CHECK-LABEL: empty_stack_check:
; CHECK-NOT: cmpq 48(%r15), %rsp
; CHECK: retq
define void @empty_stack_check() gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0)
  ret void
}

; CHECK-LABEL: rooted_stack_check:
; CHECK: cmpq 48(%r15), %rsp
define void @rooted_stack_check(ptr addrspace(1) %ref, ptr %out) gc "cangjie" {
  %tok = call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(void ()) @CJ_MCC_StackCheck, i32 0, i32 0) [ "gc-live"(ptr addrspace(1) %ref) ]
  %reloc = call ptr addrspace(1) @llvm.cj.gc.relocate.p1(token %tok, i32 0, i32 0)
  store ptr addrspace(1) %reloc, ptr %out
  ret void
}
declare token @llvm.cj.gc.statepoint(...)
declare ptr addrspace(1) @llvm.cj.gc.relocate.p1(token, i32, i32)
declare void @CJ_MCC_StackCheck()
declare i64 @other()
!llvm.module.flags = !{!0}
!0 = !{i32 2, !"HasRewrittenStatepoint", i32 1}

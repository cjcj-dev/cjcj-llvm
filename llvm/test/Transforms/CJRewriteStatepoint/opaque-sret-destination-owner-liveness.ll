; RUN: opt -opaque-pointers -verify-each -passes=cj-rewrite-statepoint -S < %s | FileCheck %s

target datalayout = "e-p:64:64-p1:64:64"

%S = type { ptr addrspace(1), i64 }

define void @fill(ptr noalias sret(%S) %result,
                  ptr addrspace(1) %input) gc "cangjie" {
entry:
  %field = getelementptr inbounds %S, ptr %result, i32 0, i32 0
  store ptr addrspace(1) %input, ptr %field
  ret void
}

; The caller owns the physical result slot.  Its use after the call keeps that
; slot enumerable at the statepoint while the callee writes through sret.
; CHECK-LABEL: define ptr addrspace(1) @caller
; CHECK: call token (...) @llvm.cj.gc.statepoint{{.*}}@fill{{.*}}[ "struct-live"(ptr %result) ]
define ptr addrspace(1) @caller(ptr addrspace(1) %input) gc "cangjie" {
entry:
  %result = alloca %S, align 8
  call void @fill(ptr sret(%S) %result, ptr addrspace(1) %input)
  %field = getelementptr inbounds %S, ptr %result, i32 0, i32 0
  %value = load ptr addrspace(1), ptr %field
  ret ptr addrspace(1) %value
}

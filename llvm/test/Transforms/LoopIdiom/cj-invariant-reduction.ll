; RUN: opt -passes='loop(loop-idiom),verify' -S %s | FileCheck %s
target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "x86_64-unknown-linux-gnu"

declare noalias ptr addrspace(1) @CJ_MCC_NewArray32(ptr, i64, i64)
declare void @escape(ptr addrspace(1))
declare void @use(i32)

define void @invariant_map(i32 %seed, i32 %bias) gc "cangjie" {
; CHECK-LABEL: define void @invariant_map(
; CHECK: outer:
; CHECK: %[[FIRST:.*]] = phi i1 [ true, %pre ], [ false, %exit ]
; CHECK: select i1 %[[FIRST]], i64 4103, i64 1
; CHECK: reduce:
; CHECK: phi i32 [ 0, %between ], [ %sum, %reduce ]
; CHECK: exit:
; CHECK: select i1 %[[FIRST]]
; CHECK: mul i32 %bias, 4103
; CHECK: add i32 %seed,
entry:
  %a = call noalias ptr addrspace(1) @CJ_MCC_NewArray32(ptr null, i64 4103, i64 poison)
  %base = getelementptr ptr, ptr addrspace(1) %a, i64 2
  br label %init
init:
  %i = phi i64 [ 0, %entry ], [ %i.next, %init ]
  %byte = trunc i64 %i to i32
  %p = getelementptr inbounds i32, ptr addrspace(1) %base, i64 %i
  store i32 %byte, ptr addrspace(1) %p
  %i.next = add i64 %i, 1
  %i.done = icmp eq i64 %i.next, 4103
  br i1 %i.done, label %pre, label %init
pre:
  %b = call noalias ptr addrspace(1) @CJ_MCC_NewArray32(ptr null, i64 4103, i64 poison)
  %dest = getelementptr ptr, ptr addrspace(1) %b, i64 2
  br label %outer
outer:
  %k = phi i32 [ 0, %pre ], [ %next, %exit ]
  br label %update
update:
  %u = phi i64 [ 0, %outer ], [ %u.next, %update ]
  %q = getelementptr inbounds i32, ptr addrspace(1) %base, i64 %u
  %before = load i32, ptr addrspace(1) %q
  %after = ashr i32 %before, 2
  %out = getelementptr inbounds i32, ptr addrspace(1) %dest, i64 %u
  store i32 %after, ptr addrspace(1) %out
  %u.next = add i64 %u, 1
  %u.done = icmp eq i64 %u.next, 4103
  br i1 %u.done, label %between, label %update
between:
  br label %reduce
reduce:
  %r = phi i64 [ 0, %between ], [ %r.next, %reduce ]
  %acc = phi i32 [ %seed, %between ], [ %sum, %reduce ]
  %s = getelementptr inbounds i32, ptr addrspace(1) %dest, i64 %r
  %v = load i32, ptr addrspace(1) %s
  %term = sdiv i32 %v, 7
  %biased = add i32 %acc, %bias
  %sum = add i32 %biased, %term
  %r.next = add i64 %r, 1
  %r.done = icmp eq i64 %r.next, 4103
  br i1 %r.done, label %exit, label %reduce
exit:
  call void @use(i32 %sum)
  %next = add i32 %k, 1
  %done = icmp eq i32 %next, 3
  br i1 %done, label %return, label %outer
return:
  ret void
}

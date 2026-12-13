; RUN: opt -passes='loop(loop-idiom),verify' -S %s | FileCheck %s
; RUN: sed '/^pre:/a\  call void @escape(ptr addrspace(1) %%a)' %s | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/add i8/add nsw i8/' %s | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^  %%byte/i\  %%div = udiv i64 %%i, 3' %s | sed 's/trunc i64 %%i/trunc i64 %%div/' | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^exit:/a\  %%low = trunc i64 %%r to i8\n  call void @use(i8 %%low)' %s | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/ashr i8 %%before/ashr i8 %%bias/' %s | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%%a, i64 2/%%a, i64 1/' %s | opt -passes='loop(loop-idiom),verify' -S | FileCheck %s --check-prefix=KEEP

; Reject captured arrays, flagged sums, a non-affine initializer, live-out
; indices, external update operands and writes overlapping the array header.
; KEEP: icmp eq i64 %u.next, 4103
; KEEP: icmp eq i64 %r.next, 4103

target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "x86_64-unknown-linux-gnu"

declare noalias ptr addrspace(1) @CJ_MCC_NewArray8(ptr, i64, i64)
declare void @escape(ptr addrspace(1))
declare void @use(i8)

define void @partial_period(i8 %seed, i8 %bias) gc "cangjie" {
; CHECK-LABEL: define void @partial_period(
; CHECK: update:
; CHECK: icmp eq i64 %u.next, 256
; CHECK: reduce:
; CHECK: icmp ult i64 %r, 7
; CHECK: select i1 {{.*}}, i8 17, i8 16
; CHECK: mul i8
; CHECK: icmp eq i64 %r.next, 256
entry:
  %a = call noalias ptr addrspace(1) @CJ_MCC_NewArray8(ptr null, i64 4103, i64 poison)
  %base = getelementptr ptr, ptr addrspace(1) %a, i64 2
  br label %init
init:
  %i = phi i64 [ 0, %entry ], [ %i.next, %init ]
  %byte = trunc i64 %i to i8
  %p = getelementptr inbounds i8, ptr addrspace(1) %base, i64 %i
  store i8 %byte, ptr addrspace(1) %p
  %i.next = add i64 %i, 1
  %i.done = icmp eq i64 %i.next, 4103
  br i1 %i.done, label %pre, label %init
pre:
  br label %outer
outer:
  %k = phi i32 [ 0, %pre ], [ %next, %exit ]
  br label %update
update:
  %u = phi i64 [ 0, %outer ], [ %u.next, %update ]
  %q = getelementptr inbounds i8, ptr addrspace(1) %base, i64 %u
  %before = load i8, ptr addrspace(1) %q
  %after = ashr i8 %before, 2
  store i8 %after, ptr addrspace(1) %q
  %u.next = add i64 %u, 1
  %u.done = icmp eq i64 %u.next, 4103
  br i1 %u.done, label %between, label %update
between:
  br label %reduce
reduce:
  %r = phi i64 [ 0, %between ], [ %r.next, %reduce ]
  %acc = phi i8 [ %seed, %between ], [ %sum, %reduce ]
  %s = getelementptr inbounds i8, ptr addrspace(1) %base, i64 %r
  %v = load i8, ptr addrspace(1) %s
  %term = sdiv i8 %v, 7
  %biased = add i8 %acc, %bias
  %sum = add i8 %biased, %term
  %r.next = add i64 %r, 1
  %r.done = icmp eq i64 %r.next, 4103
  br i1 %r.done, label %exit, label %reduce
exit:
  call void @use(i8 %sum)
  %next = add i32 %k, 1
  %done = icmp eq i32 %next, 3
  br i1 %done, label %return, label %outer
return:
  ret void
}

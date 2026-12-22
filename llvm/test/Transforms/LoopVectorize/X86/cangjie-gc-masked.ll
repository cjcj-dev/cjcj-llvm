; RUN: opt -passes=loop-vectorize -mcpu=skylake-avx512 -force-vector-width=4 -force-vector-interleave=1 -S %s | FileCheck %s

; The Cangjie GC lowering splits vectors of references into scalars. It supports
; neither calls on such vectors nor scalable vectors, so do not create them.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

; CHECK-LABEL: @masked(
; CHECK-NOT: @llvm.masked
; CHECK: ret void
define void @masked(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %c) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %cp = getelementptr inbounds i64, ptr addrspace(1) %c, i64 %i
  %cv = load i64, ptr addrspace(1) %cp, align 8
  %t = icmp sgt i64 %cv, 0
  br i1 %t, label %then, label %latch

then:
  %from = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %i
  %to = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %dst, i64 %i
  %ref = load ptr addrspace(1), ptr addrspace(1) %from, align 8
  store ptr addrspace(1) %ref, ptr addrspace(1) %to, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; CHECK-LABEL: @gather_references(
; CHECK-NOT: @llvm.masked
; CHECK: ret void
define void @gather_references(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %ix) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %kp = getelementptr inbounds i64, ptr addrspace(1) %ix, i64 %i
  %k = load i64, ptr addrspace(1) %kp, align 8
  %from = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %k
  %to = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %dst, i64 %i
  %x = load ptr addrspace(1), ptr addrspace(1) %from, align 8
  store ptr addrspace(1) %x, ptr addrspace(1) %to, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; This gather would need a vector of addresses.
; CHECK-LABEL: @gather_integers(
; CHECK-NOT: @llvm.masked
; CHECK: ret void
define void @gather_integers(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %ix) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %kp = getelementptr inbounds i64, ptr addrspace(1) %ix, i64 %i
  %k = load i64, ptr addrspace(1) %kp, align 8
  %from = getelementptr inbounds i64, ptr addrspace(1) %src, i64 %k
  %to = getelementptr inbounds i64, ptr addrspace(1) %dst, i64 %i
  %x = load i64, ptr addrspace(1) %from, align 8
  store i64 %x, ptr addrspace(1) %to, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; CHECK-LABEL: @find_last(
; CHECK-NOT: @llvm.experimental.vector.extract.last.active
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @find_last(ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %k) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %best = phi ptr addrspace(1) [ null, %entry ], [ %sel, %latch ]
  %p = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %i
  %q = getelementptr inbounds i64, ptr addrspace(1) %k, i64 %i
  %r = load ptr addrspace(1), ptr addrspace(1) %p, align 8
  %v = load i64, ptr addrspace(1) %q, align 8
  %c = icmp sgt i64 %v, 7
  %sel = select i1 %c, ptr addrspace(1) %r, ptr addrspace(1) %best
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %sel
}

; CHECK-LABEL: @masked_no_gc(
; CHECK: call <4 x ptr addrspace(1)> @llvm.masked.load.v4p1.p1(
; CHECK: call void @llvm.masked.store.v4p1.p1(
; CHECK: ret void
define void @masked_no_gc(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %c) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %cp = getelementptr inbounds i64, ptr addrspace(1) %c, i64 %i
  %cv = load i64, ptr addrspace(1) %cp, align 8
  %t = icmp sgt i64 %cv, 0
  br i1 %t, label %then, label %latch

then:
  %from = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %i
  %to = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %dst, i64 %i
  %ref = load ptr addrspace(1), ptr addrspace(1) %from, align 8
  store ptr addrspace(1) %ref, ptr addrspace(1) %to, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; CHECK-LABEL: @gather_references_no_gc(
; CHECK: call <4 x ptr addrspace(1)> @llvm.masked.gather.v4p1.v4p1(
; CHECK: ret void
define void @gather_references_no_gc(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %ix) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %kp = getelementptr inbounds i64, ptr addrspace(1) %ix, i64 %i
  %k = load i64, ptr addrspace(1) %kp, align 8
  %from = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %k
  %to = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %dst, i64 %i
  %x = load ptr addrspace(1), ptr addrspace(1) %from, align 8
  store ptr addrspace(1) %x, ptr addrspace(1) %to, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; CHECK-LABEL: @find_last_no_gc(
; CHECK: @llvm.experimental.vector.extract.last.active.v4p1(
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @find_last_no_gc(ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %k) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %best = phi ptr addrspace(1) [ null, %entry ], [ %sel, %latch ]
  %p = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %i
  %q = getelementptr inbounds i64, ptr addrspace(1) %k, i64 %i
  %r = load ptr addrspace(1), ptr addrspace(1) %p, align 8
  %v = load i64, ptr addrspace(1) %q, align 8
  %c = icmp sgt i64 %v, 7
  %sel = select i1 %c, ptr addrspace(1) %r, ptr addrspace(1) %best
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret ptr addrspace(1) %sel
}

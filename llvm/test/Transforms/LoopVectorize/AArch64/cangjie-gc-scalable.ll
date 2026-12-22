; RUN: opt -passes=loop-vectorize -mcpu=neoverse-v1 -S %s | FileCheck %s

; The Cangjie GC lowering splits vectors of references into scalars. It supports
; neither calls on such vectors nor scalable vectors, so do not create them.

target datalayout = "e-m:e-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32"
target triple = "aarch64-unknown-linux-gnu"

; CHECK-LABEL: @masked(
; CHECK-NOT: <vscale x {{[0-9]+}} x ptr addrspace(1)>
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

; CHECK-LABEL: @copy(
; CHECK-NOT: <vscale x
; CHECK: ret void
define void @copy(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %from = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %i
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

; Loops over integers in the heap can use scalable vectors.
; CHECK-LABEL: @copy_integers(
; CHECK: load <vscale x 2 x i64>, ptr addrspace(1)
; CHECK: ret void
define void @copy_integers(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %from = getelementptr inbounds i64, ptr addrspace(1) %src, i64 %i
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

; CHECK-LABEL: @copy_no_gc(
; CHECK: load <vscale x 2 x ptr addrspace(1)>
; CHECK: ret void
define void @copy_no_gc(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %from = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %i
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

; The last address is used after the loop, so it would be extracted from a vector
; of references.
; CHECK-LABEL: @escaping_address(
; CHECK-NOT: <vscale x
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @escaping_address(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %from = getelementptr inbounds i64, ptr addrspace(1) %src, i64 %i
  %to = getelementptr inbounds i64, ptr addrspace(1) %dst, i64 %i
  %x = load i64, ptr addrspace(1) %from, align 8
  store i64 %x, ptr addrspace(1) %to, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  %last = phi ptr addrspace(1) [ %to, %loop ]
  ret ptr addrspace(1) %last
}

; CHECK-LABEL: @escaping_address_no_gc(
; CHECK: extractelement <vscale x 2 x ptr addrspace(1)>
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @escaping_address_no_gc(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %from = getelementptr inbounds i64, ptr addrspace(1) %src, i64 %i
  %to = getelementptr inbounds i64, ptr addrspace(1) %dst, i64 %i
  %x = load i64, ptr addrspace(1) %from, align 8
  store i64 %x, ptr addrspace(1) %to, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  %last = phi ptr addrspace(1) [ %to, %loop ]
  ret ptr addrspace(1) %last
}

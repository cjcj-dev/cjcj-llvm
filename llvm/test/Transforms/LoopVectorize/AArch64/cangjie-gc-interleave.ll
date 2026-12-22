; RUN: opt -passes=loop-vectorize -force-vector-width=2 -force-vector-interleave=1 -S %s | FileCheck %s

; Interleave groups must not contain references in functions that use the Cangjie
; GC: the wide access would hide references in integers, which skips the store
; barrier, or load integers as references.

target datalayout = "e-m:e-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32"
target triple = "aarch64-unknown-linux-gnu"

; CHECK-LABEL: @mixed(
; CHECK-NOT: ptrtoint
; CHECK-NOT: load <4 x ptr addrspace(1)>
; CHECK-NOT: store <4 x
; CHECK: ret void
define void @mixed(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %p = getelementptr inbounds { ptr addrspace(1), i64 }, ptr addrspace(1) %src, i64 %i
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 8
  %q = getelementptr inbounds { ptr addrspace(1), i64 }, ptr addrspace(1) %dst, i64 %i
  %q1 = getelementptr inbounds i8, ptr addrspace(1) %q, i64 8
  %r = load ptr addrspace(1), ptr addrspace(1) %p, align 8
  %v = load i64, ptr addrspace(1) %p1, align 8
  %v1 = add i64 %v, 1
  store ptr addrspace(1) %r, ptr addrspace(1) %q, align 8
  store i64 %v1, ptr addrspace(1) %q1, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; CHECK-LABEL: @references(
; CHECK-NOT: <4 x ptr addrspace(1)>
; CHECK-NOT: store <4 x
; CHECK: ret void
define void @references(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %p = getelementptr inbounds { ptr addrspace(1), ptr addrspace(1) }, ptr addrspace(1) %src, i64 %i
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 8
  %q = getelementptr inbounds { ptr addrspace(1), ptr addrspace(1) }, ptr addrspace(1) %dst, i64 %i
  %q1 = getelementptr inbounds i8, ptr addrspace(1) %q, i64 8
  %r = load ptr addrspace(1), ptr addrspace(1) %p, align 8
  %v = load ptr addrspace(1), ptr addrspace(1) %p1, align 8
  store ptr addrspace(1) %r, ptr addrspace(1) %q, align 8
  store ptr addrspace(1) %v, ptr addrspace(1) %q1, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; Other functions still use interleave groups.
; CHECK-LABEL: @mixed_no_gc(
; CHECK: load <4 x
; CHECK: store <4 x
; CHECK: ret void
define void @mixed_no_gc(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %p = getelementptr inbounds { ptr addrspace(1), i64 }, ptr addrspace(1) %src, i64 %i
  %p1 = getelementptr inbounds i8, ptr addrspace(1) %p, i64 8
  %q = getelementptr inbounds { ptr addrspace(1), i64 }, ptr addrspace(1) %dst, i64 %i
  %q1 = getelementptr inbounds i8, ptr addrspace(1) %q, i64 8
  %r = load ptr addrspace(1), ptr addrspace(1) %p, align 8
  %v = load i64, ptr addrspace(1) %p1, align 8
  %v1 = add i64 %v, 1
  store ptr addrspace(1) %r, ptr addrspace(1) %q, align 8
  store i64 %v1, ptr addrspace(1) %q1, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, 1024
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

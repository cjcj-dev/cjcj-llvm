; RUN: opt -passes=loop-idiom -S < %s | FileCheck %s

; Barrier lowering must see every reference store under the Cangjie GC, so loops
; of them must not become a memset or memcpy.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

define void @clear_references(ptr addrspace(1) %base, i64 %n) gc "cangjie" {
; CHECK-LABEL: @clear_references(
; CHECK-NOT:     @llvm.memset
; CHECK:         store ptr addrspace(1) null, ptr addrspace(1) %slot
; CHECK:         ret void
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %slot = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %base, i64 %i
  store ptr addrspace(1) null, ptr addrspace(1) %slot, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

define void @copy_references(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, i64 %n) gc "cangjie" {
; CHECK-LABEL: @copy_references(
; CHECK-NOT:     @llvm.memcpy
; CHECK:         load ptr addrspace(1), ptr addrspace(1) %from
; CHECK:         store ptr addrspace(1) %ref, ptr addrspace(1) %to
; CHECK:         ret void
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %from = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %src, i64 %i
  %to = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %dst, i64 %i
  %ref = load ptr addrspace(1), ptr addrspace(1) %from, align 8
  store ptr addrspace(1) %ref, ptr addrspace(1) %to, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; Scalars have no barrier.
define void @clear_scalars(ptr addrspace(1) %base, i64 %n) gc "cangjie" {
; CHECK-LABEL: @clear_scalars(
; CHECK:         call void @llvm.memset.p1.i64(
; CHECK-NOT:     store
; CHECK:         ret void
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %slot = getelementptr inbounds i64, ptr addrspace(1) %base, i64 %i
  store i64 0, ptr addrspace(1) %slot, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; Functions without the Cangjie GC are unaffected.
define void @clear_pointers_no_gc(ptr addrspace(1) %base, i64 %n) {
; CHECK-LABEL: @clear_pointers_no_gc(
; CHECK:         call void @llvm.memset.p1.i64(
; CHECK-NOT:     store
; CHECK:         ret void
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %slot = getelementptr inbounds ptr addrspace(1), ptr addrspace(1) %base, i64 %i
  store ptr addrspace(1) null, ptr addrspace(1) %slot, align 8
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

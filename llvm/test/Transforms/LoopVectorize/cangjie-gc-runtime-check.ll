; RUN: opt -passes=loop-vectorize -force-vector-width=2 -force-vector-interleave=1 -S %s | FileCheck %s

; The Cangjie GC does not relocate integer addresses, so runtime overlap checks
; must compare pointers instead of subtracting addresses.

target datalayout = "e-i64:64-p1:64:64"

; CHECK-LABEL: @copy(
; CHECK-NOT: ptrto
; CHECK: vector.memcheck:
; CHECK-NOT: ptrto
; CHECK: icmp ult ptr addrspace(1)
; CHECK: icmp ult ptr addrspace(1)
; CHECK: vector.body:
; CHECK: ret void
define void @copy(ptr addrspace(1) %dst, ptr addrspace(1) %src, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %from = getelementptr inbounds i64, ptr addrspace(1) %src, i64 %i
  %to = getelementptr inbounds i64, ptr addrspace(1) %dst, i64 %i
  %x = load i64, ptr addrspace(1) %from, align 8
  %y = mul i64 %x, 7
  store i64 %y, ptr addrspace(1) %to, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; CHECK-LABEL: @copy_no_gc(
; CHECK: ptrtoaddr ptr addrspace(1)
; CHECK: %diff.check = icmp ult i64
; CHECK: ret void
define void @copy_no_gc(ptr addrspace(1) %dst, ptr addrspace(1) %src, i64 %n) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %latch ]
  %from = getelementptr inbounds i64, ptr addrspace(1) %src, i64 %i
  %to = getelementptr inbounds i64, ptr addrspace(1) %dst, i64 %i
  %x = load i64, ptr addrspace(1) %from, align 8
  %y = mul i64 %x, 7
  store i64 %y, ptr addrspace(1) %to, align 8
  br label %latch

latch:
  %i.next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

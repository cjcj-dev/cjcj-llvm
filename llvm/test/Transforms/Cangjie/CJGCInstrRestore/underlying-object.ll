; RUN: opt -passes=cj-gcinstr-restore -verify-each -S %s | FileCheck %s

define ptr addrspace(1) @deep_stack(i1 %choose) gc "cangjie" {
; CHECK-LABEL: define ptr addrspace(1) @deep_stack(
; CHECK:       %ref = load ptr addrspace(1), ptr addrspace(1) %slot
; CHECK-NEXT:  ret ptr addrspace(1) %ref
entry:
  %local = alloca [16 x i8]
  %p1 = getelementptr i8, ptr %local, i64 1
  %p2 = getelementptr i8, ptr %p1, i64 1
  %p3 = getelementptr i8, ptr %p2, i64 1
  %p4 = getelementptr i8, ptr %p3, i64 1
  %p5 = getelementptr i8, ptr %p4, i64 1
  %p6 = getelementptr i8, ptr %p5, i64 1
  %p7 = getelementptr i8, ptr %p6, i64 1
  %p8 = getelementptr i8, ptr %p7, i64 1
  br i1 %choose, label %branch, label %merge

branch:
  br label %merge

merge:
  %address = phi ptr [ %p8, %entry ], [ %p8, %branch ]
  %slot = addrspacecast ptr %address to ptr addrspace(1)
  %ref = load ptr addrspace(1), ptr addrspace(1) %slot
  ret ptr addrspace(1) %ref
}

define void @unreachable_phi() gc "cangjie" {
; CHECK-LABEL: define void @unreachable_phi(
; CHECK:       %slot = phi ptr addrspace(1) [ %slot, %dead ]
; CHECK-NEXT:  %ref = load ptr addrspace(1), ptr addrspace(1) %slot
entry:
  ret void

dead:
  %slot = phi ptr addrspace(1) [ %slot, %dead ]
  %ref = load ptr addrspace(1), ptr addrspace(1) %slot
  br label %dead
}

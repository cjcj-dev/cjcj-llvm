; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S %s | FileCheck %s

; A promoted loop object whose fields are exposed to a call keeps its zeroing
; at the allocation, unless every payload field is overwritten in the
; allocation block before any read or call. Then a previous iteration's
; contents can never be observed, and the zeroing stays in the preheader.

target datalayout = "e-p:64:64-p1:64:64-i64:64"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { i8 }
%Opts = type { i8, ptr addrspace(1), i64 }

@opts.ti = external global %TypeInfo, !RelatedType !0

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @borrow(ptr addrspace(1) nocapture)

define void @reinit_in_loop(i64 %count) gc "cangjie" {
; CHECK-LABEL: define void @reinit_in_loop(
; CHECK: entry:
; CHECK: call void @llvm.{{(cj\.)?}}memset
; CHECK: loop:
; CHECK-NOT: memset
; CHECK: call void @borrow(
; CHECK-NOT: memset
; CHECK: exit:
entry:
  br label %loop

loop:
  %n = phi i64 [ %count, %entry ], [ %next, %loop ]
  %o = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @opts.ti, i32 32)
  %f0 = getelementptr inbounds i8, ptr addrspace(1) %o, i64 8
  store i8 1, ptr addrspace(1) %f0
  %f1 = getelementptr inbounds i8, ptr addrspace(1) %o, i64 16
  store ptr addrspace(1) null, ptr addrspace(1) %f1
  %f2 = getelementptr inbounds i8, ptr addrspace(1) %o, i64 24
  store i64 %n, ptr addrspace(1) %f2
  call void @borrow(ptr addrspace(1) %o)
  %next = sub i64 %n, 1
  %done = icmp eq i64 %next, 0
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; The i64 field is not rewritten, so zeroing stays in the loop.
define void @partial_reinit_in_loop(i64 %count) gc "cangjie" {
; CHECK-LABEL: define void @partial_reinit_in_loop(
; CHECK: loop:
; CHECK: call void @llvm.{{(cj\.)?}}memset
; CHECK: call void @borrow(
entry:
  br label %loop

loop:
  %n = phi i64 [ %count, %entry ], [ %next, %loop ]
  %o = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @opts.ti, i32 32)
  %f0 = getelementptr inbounds i8, ptr addrspace(1) %o, i64 8
  store i8 1, ptr addrspace(1) %f0
  %f1 = getelementptr inbounds i8, ptr addrspace(1) %o, i64 16
  store ptr addrspace(1) null, ptr addrspace(1) %f1
  call void @borrow(ptr addrspace(1) %o)
  %next = sub i64 %n, 1
  %done = icmp eq i64 %next, 0
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; The call observes the fields before they are rewritten, so zeroing stays in
; the loop.
define void @call_before_reinit_in_loop(i64 %count) gc "cangjie" {
; CHECK-LABEL: define void @call_before_reinit_in_loop(
; CHECK: loop:
; CHECK: call void @llvm.{{(cj\.)?}}memset
; CHECK: call void @borrow(
entry:
  br label %loop

loop:
  %n = phi i64 [ %count, %entry ], [ %next, %loop ]
  %o = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @opts.ti, i32 32)
  call void @borrow(ptr addrspace(1) %o)
  %f0 = getelementptr inbounds i8, ptr addrspace(1) %o, i64 8
  store i8 1, ptr addrspace(1) %f0
  %f1 = getelementptr inbounds i8, ptr addrspace(1) %o, i64 16
  store ptr addrspace(1) null, ptr addrspace(1) %f1
  %f2 = getelementptr inbounds i8, ptr addrspace(1) %o, i64 24
  store i64 %n, ptr addrspace(1) %f2
  call void @borrow(ptr addrspace(1) %o)
  %next = sub i64 %n, 1
  %done = icmp eq i64 %next, 0
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

!0 = !{%Opts undef}

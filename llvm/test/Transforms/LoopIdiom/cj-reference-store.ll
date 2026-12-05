; RUN: opt -cangjie-pipeline -passes='cj-gcinstr-replace,loop(loop-idiom),cj-gcinstr-restore,verify' -S %s | FileCheck %s --implicit-check-not='call void @llvm.memcpy'

; A byte copy or zeroing loses the reference slots and their GC barriers.
target triple = "x86_64-unknown-linux-gnu"
target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"

declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...)

define void @copy_refs(i8 addrspace(1)* noalias %src, i8 addrspace(1)* noalias %dst) gc "cangjie" {
; CHECK-LABEL: define void @copy_refs(
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.ref
; CHECK: call void {{.*}}@llvm.cj.gcwrite.ref
; CHECK: ret void
entry:
  %s = bitcast i8 addrspace(1)* %src to i8 addrspace(1)* addrspace(1)*
  %d = bitcast i8 addrspace(1)* %dst to i8 addrspace(1)* addrspace(1)*
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %from = getelementptr i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %s, i64 %i
  %to = getelementptr i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %d, i64 %i
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %src, i8 addrspace(1)* addrspace(1)* %from)
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* %ref, i8 addrspace(1)* %dst, i8 addrspace(1)* addrspace(1)* %to, i32 1)
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; An AS0 destination still needs the source load barrier. Replace tags the
; intrinsic in the first loop before LoopIdiom sees it. The second loop
; exercises the typed fallback for loads without a marker.
define void @copy_heap_refs_to_as0(i8 addrspace(1)* noalias %src, i8 addrspace(1)** noalias %dst) gc "cangjie" {
; CHECK-LABEL: define void @copy_heap_refs_to_as0(
; CHECK: %[[TAGGED:.*]] = call i8 addrspace(1)* @llvm.cj.gcread.ref
; CHECK-NEXT: store i8 addrspace(1)* %[[TAGGED]], i8 addrspace(1)** %to
; CHECK: ret void
entry:
  %s = bitcast i8 addrspace(1)* %src to i8 addrspace(1)* addrspace(1)*
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %from = getelementptr i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %s, i64 %i
  %to = getelementptr i8 addrspace(1)*, i8 addrspace(1)** %dst, i64 %i
  %ref = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %src, i8 addrspace(1)* addrspace(1)* %from)
  store i8 addrspace(1)* %ref, i8 addrspace(1)** %to
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

define void @copy_heap_refs_to_as0_untagged(i8 addrspace(1)* addrspace(1)* noalias %src, i8 addrspace(1)** noalias %dst) gc "cangjie" {
; CHECK-LABEL: define void @copy_heap_refs_to_as0_untagged(
; CHECK: %[[UNTAGGED:.*]] = call i8 addrspace(1)* @llvm.cj.gcread.ref
; CHECK-NEXT: store i8 addrspace(1)* %[[UNTAGGED]], i8 addrspace(1)** %to
; CHECK: ret void
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %from = getelementptr i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %src, i64 %i
  %to = getelementptr i8 addrspace(1)*, i8 addrspace(1)** %dst, i64 %i
  %ref = load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %from
  store i8 addrspace(1)* %ref, i8 addrspace(1)** %to
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

define void @clear_refs(i8 addrspace(1)* %dst) gc "cangjie" {
; CHECK-LABEL: define void @clear_refs(
; CHECK-NOT: call void @llvm.memset
; CHECK: call void {{.*}}@llvm.cj.gcwrite.ref(i8 addrspace(1)* null, {{.*}}i32 1)
; CHECK-NOT: call void @llvm.memset
; CHECK: ret void
entry:
  %d = bitcast i8 addrspace(1)* %dst to i8 addrspace(1)* addrspace(1)*
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %to = getelementptr i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %d, i64 %i
  call void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*, ...) @llvm.cj.gcwrite.ref(i8 addrspace(1)* null, i8 addrspace(1)* %dst, i8 addrspace(1)* addrspace(1)* %to, i32 1)
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

define void @clear_primitives(i8 addrspace(1)* %dst) gc "cangjie" {
; CHECK-LABEL: define void @clear_primitives(
; CHECK: call void @llvm.memset.p1i8.i64
; CHECK: ret void
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %to = getelementptr i8, i8 addrspace(1)* %dst, i64 %i
  store i8 0, i8 addrspace(1)* %to
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 64
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S %s | FileCheck %s
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -cj-disable-partial-ea -S %s | FileCheck %s --check-prefixes=CHECK,NOPEA

; An equality test against null does not publish an allocation, so it must not
; mark the object escaped, neither locally nor in a callee's parameter summary.
; Comparisons against other pointers can observe identity and still escape.

target datalayout = "e-p:64:64-p1:64:64-i64:64"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { i8 }
%Holder = type { i64 }

@holder.ti = external global %TypeInfo, !RelatedType !0
@final.ti = external global %TypeInfo, !RelatedType !0 #0
@heap.ref = global ptr addrspace(1) null

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare void @capture(ptr addrspace(1))

define i64 @callee_null_check(ptr addrspace(1) %p) noinline gc "cangjie" {
entry:
  %isnull = icmp eq ptr addrspace(1) %p, null
  br i1 %isnull, label %none, label %some
none:
  ret i64 0
some:
  %field = getelementptr inbounds i8, ptr addrspace(1) %p, i64 8
  %r = load i64, ptr addrspace(1) %field, align 8
  ret i64 %r
}

define i64 @callee_null_check_then_store(ptr addrspace(1) %p) noinline gc "cangjie" {
entry:
  %nonnull = icmp ne ptr addrspace(1) null, %p
  br i1 %nonnull, label %some, label %none
none:
  ret i64 0
some:
  store ptr addrspace(1) %p, ptr @heap.ref, align 8
  ret i64 1
}

define ptr addrspace(1) @callee_null_check_then_return(ptr addrspace(1) %p) noinline gc "cangjie" {
entry:
  %isnull = icmp eq ptr addrspace(1) %p, null
  br i1 %isnull, label %none, label %some
none:
  ret ptr addrspace(1) null
some:
  ret ptr addrspace(1) %p
}

; The callee only null-checks and reads its parameter, so the caller's object
; stays local.
; CHECK-LABEL: define i64 @pass_to_null_checking_callee(
; CHECK: [[OBJ:%.*]] = alloca { ptr, %Holder }
; CHECK-NOT: @CJ_MCC_NewObject(
; CHECK: call i64 @callee_null_check(ptr addrspace(1)
; CHECK: ret i64
define i64 @pass_to_null_checking_callee(i64 %v) gc "cangjie" {
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %object, i64 8
  store i64 %v, ptr addrspace(1) %field, align 8
  %r = call i64 @callee_null_check(ptr addrspace(1) %object)
  ret i64 %r
}

; The null constant may be either operand.
; CHECK-LABEL: define i64 @local_null_check(
; CHECK: [[OBJ:%.*]] = alloca { ptr, %Holder }
; CHECK-NOT: @CJ_MCC_NewObject(
; CHECK: [[CAST:%.*]] = addrspacecast ptr [[OBJ]] to ptr addrspace(1)
; CHECK: icmp ne ptr addrspace(1) null, [[CAST]]
define i64 @local_null_check(i64 %v) gc "cangjie" {
entry:
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %nonnull = icmp ne ptr addrspace(1) null, %object
  br i1 %nonnull, label %some, label %none
none:
  ret i64 0
some:
  %field = getelementptr inbounds i8, ptr addrspace(1) %object, i64 8
  store i64 %v, ptr addrspace(1) %field, align 8
  %r = load i64, ptr addrspace(1) %field, align 8
  ret i64 %r
}

; CHECK-LABEL: define i64 @pass_to_null_check_then_store(
; CHECK: call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: ret i64
define i64 @pass_to_null_check_then_store(i64 %v) gc "cangjie" {
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %object, i64 8
  store i64 %v, ptr addrspace(1) %field, align 8
  %r = call i64 @callee_null_check_then_store(ptr addrspace(1) %object)
  ret i64 %r
}

; CHECK-LABEL: define ptr addrspace(1) @pass_to_null_check_then_return(
; CHECK: call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: ret ptr addrspace(1)
define ptr addrspace(1) @pass_to_null_check_then_return(i64 %v) gc "cangjie" {
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %object, i64 8
  store i64 %v, ptr addrspace(1) %field, align 8
  %r = call ptr addrspace(1) @callee_null_check_then_return(ptr addrspace(1) %object)
  ret ptr addrspace(1) %r
}

; CHECK-LABEL: define i1 @null_check_then_capture(
; CHECK: call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: call void @capture(
define i1 @null_check_then_capture() gc "cangjie" {
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %isnull = icmp eq ptr addrspace(1) %object, null
  call void @capture(ptr addrspace(1) %object)
  ret i1 %isnull
}

; CHECK-LABEL: define i1 @null_check_then_heap_store(
; CHECK: call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: @llvm.cj.gcwrite.ref(
define i1 @null_check_then_heap_store(ptr addrspace(1) %other) gc "cangjie" {
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %isnull = icmp eq ptr addrspace(1) %object, null
  %slot = getelementptr inbounds i8, ptr addrspace(1) %other, i64 8
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %object, ptr addrspace(1) %other, ptr addrspace(1) %slot)
  ret i1 %isnull
}

; Objects with finalizers stay on the heap even when only null-checked.
; CHECK-LABEL: define i64 @finalizer_null_check(
; CHECK: call ptr addrspace(1) @CJ_MCC_NewObject(ptr @final.ti
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: ret i64
define i64 @finalizer_null_check(i64 %v) gc "cangjie" {
entry:
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @final.ti, i32 16)
  %isnull = icmp eq ptr addrspace(1) %object, null
  br i1 %isnull, label %none, label %some
none:
  ret i64 0
some:
  %field = getelementptr inbounds i8, ptr addrspace(1) %object, i64 8
  store i64 %v, ptr addrspace(1) %field, align 8
  %r = load i64, ptr addrspace(1) %field, align 8
  ret i64 %r
}

; Comparing against another pointer observes identity. A hoisted loop alloca
; would make objects from different iterations compare equal.
; CHECK-LABEL: define i1 @compare_with_other(
; NOPEA: call ptr addrspace(1) @CJ_MCC_NewObject(
; NOPEA-NOT: alloca { ptr, %Holder }
; NOPEA: icmp eq ptr addrspace(1) %object, %other
define i1 @compare_with_other(i64 %v, ptr addrspace(1) %other) gc "cangjie" {
  %object = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %object, i64 8
  store i64 %v, ptr addrspace(1) %field, align 8
  %same = icmp eq ptr addrspace(1) %object, %other
  ret i1 %same
}

; CHECK-LABEL: define i1 @compare_across_iterations(
; NOPEA-NOT: alloca { ptr, %Holder }
; NOPEA: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; NOPEA: icmp eq ptr addrspace(1) %obj, %prev
define i1 @compare_across_iterations(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %loop ]
  %prev = phi ptr addrspace(1) [ null, %entry ], [ %obj, %loop ]
  %anysame = phi i1 [ false, %entry ], [ %acc, %loop ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %same = icmp eq ptr addrspace(1) %obj, %prev
  %acc = or i1 %anysame, %same
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i1 %acc
}

attributes #0 = { "HasFinalizer" }

!0 = !{%Holder undef}

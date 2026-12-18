; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S %s | FileCheck %s
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -cj-disable-partial-ea -S %s | FileCheck %s

; A loop allocation is promoted to a single alloca hoisted out of the loop, so
; every iteration reuses the same address. A pointer comparison that can see
; objects from different iterations would then wrongly compare equal, so such
; comparisons must keep the allocation on the heap. Null checks stay
; promotable because neither the heap object nor the alloca is ever null.

target datalayout = "e-p:64:64-p1:64:64-i64:64"
target triple = "x86_64-unknown-linux-gnu"

%TypeInfo = type { i8 }
%Holder = type { i64 }

@holder.ti = external global %TypeInfo, !RelatedType !0

declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)

; CHECK-LABEL: define i1 @eq_prev_in_loop(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %same = icmp eq ptr addrspace(1) %obj, %prev
define i1 @eq_prev_in_loop(i64 %n) gc "cangjie" {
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

; The loop-carried value may be the first operand and the predicate ne.
; CHECK-LABEL: define i1 @ne_prev_swapped(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %diff = icmp ne ptr addrspace(1) %prev, %obj
define i1 @ne_prev_swapped(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %loop ]
  %prev = phi ptr addrspace(1) [ null, %entry ], [ %obj, %loop ]
  %alldiff = phi i1 [ true, %entry ], [ %acc, %loop ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %diff = icmp ne ptr addrspace(1) %prev, %obj
  %acc = and i1 %alldiff, %diff
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i1 %acc
}

; The comparison happens after the loop, on the last two objects.
; CHECK-LABEL: define i1 @eq_prev_after_loop(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %same = icmp eq ptr addrspace(1) %obj, %prev
define i1 @eq_prev_after_loop(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %loop ]
  %prev = phi ptr addrspace(1) [ null, %entry ], [ %obj, %loop ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  %same = icmp eq ptr addrspace(1) %obj, %prev
  ret i1 %same
}

; The previous object reaches the comparison through a select.
; CHECK-LABEL: define i1 @eq_prev_through_select(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %same = icmp eq ptr addrspace(1) %obj, %sel
define i1 @eq_prev_through_select(i64 %n, i1 %c) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %loop ]
  %prev = phi ptr addrspace(1) [ null, %entry ], [ %obj, %loop ]
  %anysame = phi i1 [ false, %entry ], [ %acc, %loop ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %sel = select i1 %c, ptr addrspace(1) %prev, ptr addrspace(1) null
  %same = icmp eq ptr addrspace(1) %obj, %sel
  %acc = or i1 %anysame, %same
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i1 %acc
}

; Comparing interior pointers of two iterations' objects observes identity too.
; CHECK-LABEL: define i1 @eq_prev_field_addr(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %same = icmp eq ptr addrspace(1) %field, %prevfield
define i1 @eq_prev_field_addr(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %loop ]
  %prevfield = phi ptr addrspace(1) [ null, %entry ], [ %field, %loop ]
  %anysame = phi i1 [ false, %entry ], [ %acc, %loop ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %same = icmp eq ptr addrspace(1) %field, %prevfield
  %acc = or i1 %anysame, %same
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i1 %acc
}

; The allocation sits in an inner loop and is hoisted to the outermost
; preheader, so objects from different outer iterations would collide too.
; CHECK-LABEL: define i1 @eq_prev_nested_loop(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %same = icmp eq ptr addrspace(1) %obj, %prev
define i1 @eq_prev_nested_loop(i64 %n, i64 %m) gc "cangjie" {
entry:
  br label %outer
outer:
  %o = phi i64 [ 0, %entry ], [ %onext, %outer.latch ]
  %prev.o = phi ptr addrspace(1) [ null, %entry ], [ %obj, %outer.latch ]
  %any.o = phi i1 [ false, %entry ], [ %acc, %outer.latch ]
  br label %inner
inner:
  %i = phi i64 [ 0, %outer ], [ %inext, %inner ]
  %prev = phi ptr addrspace(1) [ %prev.o, %outer ], [ %obj, %inner ]
  %any = phi i1 [ %any.o, %outer ], [ %acc, %inner ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %same = icmp eq ptr addrspace(1) %obj, %prev
  %acc = or i1 %any, %same
  %inext = add i64 %i, 1
  %idone = icmp eq i64 %inext, %m
  br i1 %idone, label %outer.latch, label %inner
outer.latch:
  %onext = add i64 %o, 1
  %odone = icmp eq i64 %onext, %n
  br i1 %odone, label %exit, label %outer
exit:
  ret i1 %acc
}

; Two allocations compared with each other observe identity as well.
; CHECK-LABEL: define i1 @eq_two_allocations(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %a = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %b = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %same = icmp eq ptr addrspace(1) %a, %b
define i1 @eq_two_allocations(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %loop ]
  %anysame = phi i1 [ false, %entry ], [ %acc, %loop ]
  %a = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %b = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %same = icmp eq ptr addrspace(1) %a, %b
  %acc = or i1 %anysame, %same
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i1 %acc
}

; The allocation reaches the comparison only through loop-carried phis.
; CHECK-LABEL: define i1 @phi_only_in_loop(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %same = icmp eq ptr addrspace(1) %prev, %pp
define i1 @phi_only_in_loop(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %loop ]
  %prev = phi ptr addrspace(1) [ null, %entry ], [ %obj, %loop ]
  %pp = phi ptr addrspace(1) [ null, %entry ], [ %prev, %loop ]
  %any = phi i1 [ false, %entry ], [ %acc, %loop ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %same = icmp eq ptr addrspace(1) %prev, %pp
  %acc = or i1 %any, %same
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i1 %acc
}

; CHECK-LABEL: define i1 @phi_only_after_loop(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %same = icmp eq ptr addrspace(1) %prev, %pp
define i1 @phi_only_after_loop(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %loop ]
  %prev = phi ptr addrspace(1) [ null, %entry ], [ %obj, %loop ]
  %pp = phi ptr addrspace(1) [ null, %entry ], [ %prev, %loop ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  %same = icmp eq ptr addrspace(1) %prev, %pp
  ret i1 %same
}

; The comparison runs only on one path through the loop body.
; CHECK-LABEL: define i1 @conditional_compare(
; CHECK-NOT: alloca { ptr, %Holder }
; CHECK: %obj = call ptr addrspace(1) @CJ_MCC_NewObject(
; CHECK: %s = icmp eq ptr addrspace(1) %obj, %prev
define i1 @conditional_compare(i64 %n, i1 %c) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %latch ]
  %prev = phi ptr addrspace(1) [ null, %entry ], [ %obj, %latch ]
  %any = phi i1 [ false, %entry ], [ %acc, %latch ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  br i1 %c, label %cmp, label %latch
cmp:
  %s = icmp eq ptr addrspace(1) %obj, %prev
  br label %latch
latch:
  %same = phi i1 [ false, %loop ], [ %s, %cmp ]
  %acc = or i1 %any, %same
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i1 %acc
}

; A null check on a loop allocation does not observe identity, so the object
; is still promoted.
; CHECK-LABEL: define i64 @null_check_in_loop(
; CHECK: alloca { ptr, %Holder }
; CHECK-NOT: @CJ_MCC_NewObject(
; CHECK: icmp eq ptr addrspace(1) %{{.*}}, null
; CHECK: ret i64
define i64 @null_check_in_loop(i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %latch ]
  %sum = phi i64 [ 0, %entry ], [ %sumnext, %latch ]
  %obj = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @holder.ti, i32 16)
  %isnull = icmp eq ptr addrspace(1) %obj, null
  br i1 %isnull, label %latch, label %use
use:
  %field = getelementptr inbounds i8, ptr addrspace(1) %obj, i64 8
  store i64 %i, ptr addrspace(1) %field, align 8
  %v = load i64, ptr addrspace(1) %field, align 8
  br label %latch
latch:
  %add = phi i64 [ 0, %loop ], [ %v, %use ]
  %sumnext = add i64 %sum, %add
  %inext = add i64 %i, 1
  %done = icmp eq i64 %inext, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i64 %sumnext
}

!0 = !{%Holder undef}

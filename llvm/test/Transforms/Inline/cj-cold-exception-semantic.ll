; RUN: opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=15 -S %s | FileCheck %s
;
; Verify semantic cold-exception recognition and complete unreachable-block
; legality checking in InlineCost (no hardcoded mangled exception names, no
; ExecptionBB unreachable-block skipping):
; 1. Callee with "cj.exception.tail" attribute is discounted and inlined.
; 2. CJ_MCC_ThrowException fed by a "cj.exception.factory" call is discounted
;    and inlined.
; 3. Plain CJ_MCC_ThrowException fed by an unattributed callee even with a
;    legacy mangled exception name is NOT discounted (stays out-of-line).
; 4. An unreachable block calling an arbitrary non-exception helper alongside
;    a noduplicate or returns_twice call MUST still be visited for legality and
;    prevent illegal inlining.

declare void @any_tail_helper() #0
declare i8 addrspace(1)* @any_factory_helper() #1
declare i8 addrspace(1)* @"_CNat17OverflowException6<init>H"()
declare void @CJ_MCC_ThrowException(i8 addrspace(1)*)
declare void @custom_abort()
declare void @nd_op() noduplicate
declare void @rt_op() returns_twice

@g = external global i32

define i32 @callee_tail_attr(i32 %v) gc "cangjie" {
entry:
  %bad = icmp slt i32 %v, 0
  br i1 %bad, label %throw, label %ok, !prof !0
ok:
  ret i32 %v
throw:
  store volatile i32 0, i32* @g
  store volatile i32 1, i32* @g
  store volatile i32 2, i32* @g
  store volatile i32 3, i32* @g
  store volatile i32 4, i32* @g
  store volatile i32 5, i32* @g
  store volatile i32 6, i32* @g
  store volatile i32 7, i32* @g
  store volatile i32 8, i32* @g
  store volatile i32 9, i32* @g
  store volatile i32 10, i32* @g
  store volatile i32 11, i32* @g
  store volatile i32 12, i32* @g
  store volatile i32 13, i32* @g
  store volatile i32 14, i32* @g
  store volatile i32 15, i32* @g
  call void @any_tail_helper()
  unreachable
}

; CHECK-LABEL: define i32 @caller_tail_attr(
; CHECK-NOT: call i32 @callee_tail_attr(
; CHECK: call void @any_tail_helper()
define i32 @caller_tail_attr(i32 %x) gc "cangjie" {
  %r = call i32 @callee_tail_attr(i32 %x)
  ret i32 %r
}

define i32 @callee_factory_attr(i32 %v) gc "cangjie" {
entry:
  %bad = icmp slt i32 %v, 0
  br i1 %bad, label %throw, label %ok, !prof !0
ok:
  ret i32 %v
throw:
  store volatile i32 0, i32* @g
  store volatile i32 1, i32* @g
  store volatile i32 2, i32* @g
  store volatile i32 3, i32* @g
  store volatile i32 4, i32* @g
  store volatile i32 5, i32* @g
  store volatile i32 6, i32* @g
  store volatile i32 7, i32* @g
  store volatile i32 8, i32* @g
  store volatile i32 9, i32* @g
  store volatile i32 10, i32* @g
  store volatile i32 11, i32* @g
  store volatile i32 12, i32* @g
  store volatile i32 13, i32* @g
  store volatile i32 14, i32* @g
  store volatile i32 15, i32* @g
  %e = call i8 addrspace(1)* @any_factory_helper()
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %e)
  unreachable
}

; CHECK-LABEL: define i32 @caller_factory_attr(
; CHECK-NOT: call i32 @callee_factory_attr(
; CHECK: call i8 addrspace(1)* @any_factory_helper()
define i32 @caller_factory_attr(i32 %x) gc "cangjie" {
  %r = call i32 @callee_factory_attr(i32 %x)
  ret i32 %r
}

define i32 @callee_unattributed_mangled(i32 %v) gc "cangjie" {
entry:
  %bad = icmp slt i32 %v, 0
  br i1 %bad, label %throw, label %ok, !prof !0
ok:
  ret i32 %v
throw:
  store volatile i32 0, i32* @g
  store volatile i32 1, i32* @g
  store volatile i32 2, i32* @g
  store volatile i32 3, i32* @g
  store volatile i32 4, i32* @g
  store volatile i32 5, i32* @g
  store volatile i32 6, i32* @g
  store volatile i32 7, i32* @g
  store volatile i32 8, i32* @g
  store volatile i32 9, i32* @g
  store volatile i32 10, i32* @g
  store volatile i32 11, i32* @g
  store volatile i32 12, i32* @g
  store volatile i32 13, i32* @g
  store volatile i32 14, i32* @g
  store volatile i32 15, i32* @g
  %e = call i8 addrspace(1)* @"_CNat17OverflowException6<init>H"()
  call void @CJ_MCC_ThrowException(i8 addrspace(1)* %e)
  unreachable
}

; CHECK-LABEL: define i32 @caller_unattributed_mangled(
; CHECK: call i32 @callee_unattributed_mangled(
define i32 @caller_unattributed_mangled(i32 %x) gc "cangjie" {
  %r = call i32 @callee_unattributed_mangled(i32 %x)
  ret i32 %r
}

define internal void @callee_unreachable_noduplicate(i1 %c) gc "cangjie" {
entry:
  br i1 %c, label %abort, label %ok
abort:
  call void @nd_op()
  call void @custom_abort()
  unreachable
ok:
  ret void
}

; CHECK-LABEL: define void @caller_noduplicate(
; CHECK: call void @callee_unreachable_noduplicate(i1 %a)
; CHECK: call void @callee_unreachable_noduplicate(i1 %b)
define void @caller_noduplicate(i1 %a, i1 %b) gc "cangjie" {
  call void @callee_unreachable_noduplicate(i1 %a)
  call void @callee_unreachable_noduplicate(i1 %b)
  ret void
}

define internal void @callee_unreachable_returns_twice(i1 %c) gc "cangjie" {
entry:
  br i1 %c, label %abort, label %ok
abort:
  call void @rt_op()
  call void @custom_abort()
  unreachable
ok:
  ret void
}

; CHECK-LABEL: define void @caller_returns_twice(
; CHECK: call void @callee_unreachable_returns_twice(i1 %a)
define void @caller_returns_twice(i1 %a) gc "cangjie" {
  call void @callee_unreachable_returns_twice(i1 %a)
  ret void
}

attributes #0 = { "cj.exception.tail" }
attributes #1 = { "cj.exception.factory" }
!0 = !{!"branch_weights", i32 1, i32 2000}

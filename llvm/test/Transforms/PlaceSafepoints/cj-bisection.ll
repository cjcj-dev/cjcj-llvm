; RUN: opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -spp-counted-loop-trip-width=16 -S %s | FileCheck %s
; RUN: sed 's/18, %entry/4611686018427387904, %entry/;s/9, %entry/2305843009213693952, %entry/' %s | opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -spp-counted-loop-trip-width=16 -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%mid, -1/%mid, 1/' %s | opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/9, %entry/30, %entry/' %s | opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -spp-all-backedges -S %s | FileCheck %s --check-prefix=KEEP
; RUN: opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -spp-split-backedge -S %s | FileCheck %s --check-prefix=SPLIT
; RUN: opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -spp-counted-loop-trip-width=64 -S %s | FileCheck %s --check-prefix=WIDE

; A signed midpoint can overflow if twice the initial upper endpoint
; exceeds INT_MAX. Both updates must strictly shrink the interval.
; CHECK-LABEL: @search(
; CHECK: @CJ_MCC_HandleSafepoint
; CHECK: search.loop:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: ret void
; KEEP-LABEL: @search(
; KEEP: search.loop:
; KEEP: @CJ_MCC_HandleSafepoint
define void @search(ptr %data) gc "cangjie" {
entry:
  br label %search.loop

search.loop:
  %low = phi i64 [ 0, %entry ], [ %l, %latch ]
  %high = phi i64 [ 18, %entry ], [ %h, %latch ]
  %mid = phi i64 [ 9, %entry ], [ %next, %latch ]
  %p = getelementptr i8, ptr %data, i64 %mid
  %v = load i8, ptr %p
  %left = icmp eq i8 %v, 0
  br i1 %left, label %lower, label %raise

lower:
  %dec = add i64 %mid, -1
  br label %latch

raise:
  %inc = add i64 %mid, 1
  br label %latch

latch:
  %l = phi i64 [ %inc, %raise ], [ %low, %lower ]
  %h = phi i64 [ %dec, %lower ], [ %high, %raise ]
  %sum = add i64 %l, %h
  %next = ashr i64 %sum, 1
  %done = icmp sgt i64 %l, %h
  br i1 %done, label %exit, label %search.loop

exit:
  ret void
}

; An unsplit poll also executes on the inner loop's exit edge.
; CHECK-LABEL: @nested(
; CHECK: inner:
; CHECK: @CJ_MCC_HandleSafepoint
; CHECK: outer.latch:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: ret void
; SPLIT-LABEL: @nested(
; SPLIT: inner:
; SPLIT-COUNT-2: @CJ_MCC_HandleSafepoint
define void @nested(i1 %again, i1 %more) gc "cangjie" {
entry:
  br label %outer

outer:
  br label %inner

inner:
  br i1 %again, label %inner, label %outer.latch

outer.latch:
  br i1 %more, label %outer, label %exit

exit:
  ret void
}

; Even a single bypass path requires a separate poll.
; CHECK-LABEL: @bypass(
; CHECK: inner:
; CHECK: @CJ_MCC_HandleSafepoint
; CHECK: outer.latch:
; CHECK: @CJ_MCC_HandleSafepoint
define void @bypass(i1 %skip, i1 %again, i1 %more) gc "cangjie" {
entry:
  br label %outer

outer:
  br i1 %skip, label %outer.latch, label %inner

inner:
  br i1 %again, label %inner, label %outer.latch

outer.latch:
  br i1 %more, label %outer, label %exit

exit:
  ret void
}

; Two trips inside 2^63 trips cannot fit a 64-bit trip count.
; WIDE-LABEL: @product(
; WIDE: inner:
; WIDE-NOT: @CJ_MCC_HandleSafepoint
; WIDE: outer.latch:
; WIDE: @CJ_MCC_HandleSafepoint
define void @product() gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %inc, %outer.latch ]
  br label %inner

inner:
  %j = phi i64 [ 0, %outer ], [ %next, %inner ]
  %next = add i64 %j, 1
  %two = icmp eq i64 %next, 2
  br i1 %two, label %outer.latch, label %inner

outer.latch:
  %inc = add i64 %i, 1
  %done = icmp eq i64 %inc, -9223372036854775808
  br i1 %done, label %exit, label %outer

exit:
  ret void
}

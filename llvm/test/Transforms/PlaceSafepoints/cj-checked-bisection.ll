; RUN: opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -spp-counted-loop-trip-width=6 -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -spp-counted-loop-trip-width=5 -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/label %exit, label %latch/label %latch, label %exit/' %s | opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/br i1 %overflow/br i1 %left/' %s | opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%mid, -1/%mid, 1/' %s | opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/i64 %l, i64 %h/i64 %l, i64 %low/' %s | opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/sum = phi/s/%last/0/' %s | opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -S | FileCheck %s --check-prefix=KEEP
; RUN: opt --cangjie-pipeline -enable-new-pm=0 -place-safepoints -spp-all-backedges -S %s | FileCheck %s --check-prefix=KEEP

; The loop carries the sum, with an overflow exit before the latch.
; CHECK-LABEL: @checked(
; CHECK: @CJ_MCC_HandleSafepoint
; CHECK: search:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: ret void
; KEEP-LABEL: @checked(
; KEEP: search:
; KEEP: @CJ_MCC_HandleSafepoint
define void @checked(i64 %last, ptr %data) gc "cangjie" {
entry:
  br label %search

search:
  %low = phi i64 [ 0, %entry ], [ %l, %latch ]
  %high = phi i64 [ %last, %entry ], [ %h, %latch ]
  %sum = phi i64 [ %last, %entry ], [ %next, %latch ]
  %mid = ashr i64 %sum, 1
  %p = getelementptr i8, ptr %data, i64 %mid
  %v = load i8, ptr %p
  %left = icmp eq i8 %v, 0
  br i1 %left, label %lower, label %raise

lower:
  %dec = add i64 %mid, -1
  br label %merge

raise:
  %inc = add i64 %mid, 1
  br label %merge

merge:
  %l = phi i64 [ %inc, %raise ], [ %low, %lower ]
  %h = phi i64 [ %dec, %lower ], [ %high, %raise ]
  %pair = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %l, i64 %h)
  %next = extractvalue { i64, i1 } %pair, 0
  %overflow = extractvalue { i64, i1 } %pair, 1
  br i1 %overflow, label %exit, label %latch

latch:
  %done = icmp sgt i64 %l, %h
  br i1 %done, label %exit, label %search

exit:
  ret void
}

declare { i64, i1 } @llvm.sadd.with.overflow.i64(i64, i64)

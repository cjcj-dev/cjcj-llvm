; REQUIRES: x86-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -unroll-threshold=100 -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/gc "cangjie"/optsize gc "cangjie"/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; CALL //' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -S | FileCheck %s --check-prefix=KEEP

; Repeated induction shifts become immediates only after full unrolling.
; CHECK-LABEL: @shifts(
; CHECK-NOT: phi i64
; CHECK: ashr i64 {{.*}}, 23
; CHECK: ret i64
; KEEP-LABEL: @shifts(
; KEEP: phi i64
define i64 @shifts(i64 %x, i64 %y, ptr %p) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %a = phi i64 [ %x, %entry ], [ %newa, %loop ]
  %b = phi i64 [ %y, %entry ], [ %newb, %loop ]
  ; CALL call void @poll()
  %sa = ashr i64 %a, %i
  %sb = ashr i64 %b, %i
  %slot = getelementptr i64, ptr %p, i64 %i
  %v = load i64, ptr %slot
  %r = add i64 %sa, %v
  %s = sub i64 %sb, %v
  %newa = xor i64 %s, %a
  %newb = xor i64 %r, %b
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, 24
  br i1 %done, label %exit, label %loop

exit:
  %result = add i64 %newa, %newb
  ret i64 %result
}

; Constant subranges select different initialization stores. The arrays
; may alias, so retain the original order where the ranges overlap.
; CHECK-LABEL: @initialize(
; CHECK-NOT: phi i64
; CHECK: store i64 1
; CHECK: store i64 2
; CHECK: ret void
; KEEP-LABEL: @initialize(
; KEEP: phi i64
define void @initialize(ptr %a, ptr %b) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ -4, %entry ], [ %next, %latch ]
  ; CALL call void @poll()
  %first = icmp sgt i64 %i, 0
  br i1 %first, label %write.a, label %test

write.a:
  %pa = getelementptr i64, ptr %a, i64 %i
  store i64 1, ptr %pa
  br label %test

test:
  %second = icmp slt i64 %i, 10
  br i1 %second, label %write.b, label %latch

write.b:
  %pb = getelementptr i64, ptr %b, i64 %i
  store i64 2, ptr %pb
  br label %latch

latch:
  %next = add nsw i64 %i, 1
  %done = icmp eq i64 %next, 20
  br i1 %done, label %exit, label %loop

exit:
  ret void
}
declare void @poll()

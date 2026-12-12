; REQUIRES: x86-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll-full -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll-full -unroll-threshold=150 -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/gc "cangjie"/optsize gc "cangjie"/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll-full -S | FileCheck %s --check-prefix=KEEP

; CHECK-LABEL: @grow(
; CHECK-NOT: shl i64 32
; CHECK: icmp {{.*}} 32
; CHECK: icmp {{.*}} 64
; CHECK: icmp {{.*}} 128
; KEEP-LABEL: @grow(
; KEEP: shl i64 32, %stage
define void @grow(ptr %p) gc "cangjie" {
entry:
  br label %outer
outer:
  %stage = phi i64 [ 0, %entry ], [ %inc, %latch ]
  %n = shl i64 32, %stage
  br label %inner
inner:
  %i = phi i64 [ 0, %outer ], [ %next, %inner ]
  %addr = getelementptr i64, ptr %p, i64 %i
  %v = load i64, ptr %addr
  %a = udiv i64 %v, %n
  %b = urem i64 %a, %v
  %c = udiv i64 %b, %n
  %d = urem i64 %c, %v
  %e = udiv i64 %d, %n
  %f = urem i64 %e, %v
  %g = udiv i64 %f, %n
  %h = urem i64 %g, %v
  %v1 = udiv i64 %h, %n
  %v2 = urem i64 %v1, %v
  %v3 = udiv i64 %v2, %n
  %v4 = urem i64 %v3, %v
  store i64 %v4, ptr %addr
  %next = add nuw i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %latch, label %inner
latch:
  %inc = add nuw i64 %stage, 1
  %last = icmp eq i64 %inc, 3
  br i1 %last, label %exit, label %outer
exit:
  ret void
}

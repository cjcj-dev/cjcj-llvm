; REQUIRES: x86-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -unroll-threshold=100 -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/gc "cangjie"/optsize gc "cangjie"/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -S | FileCheck %s --check-prefix=KEEP

; CHECK-LABEL: @swap(
; CHECK-NOT: phi i64
; CHECK: getelementptr inbounds i64, ptr %p, i64 2
; CHECK: ret void
; KEEP-LABEL: @swap(
; KEEP: phi i64
define void @swap(ptr %p, i64 %end) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 1, %entry ], [ %inc, %body ]
  %j = phi i64 [ %end, %entry ], [ %dec, %body ]
  %stop = icmp eq i64 %i, 16
  br i1 %stop, label %fail, label %check
check:
  %oob = icmp ugt i64 %j, 15
  br i1 %oob, label %fail, label %body
body:
  %a = getelementptr inbounds i64, ptr %p, i64 %i
  %b = getelementptr inbounds i64, ptr %p, i64 %j
  %x = load i64, ptr %a
  %y = load i64, ptr %b
  store i64 %x, ptr %b
  store i64 %y, ptr %a
  %inc = add nuw nsw i64 %i, 1
  %dec = add nsw i64 %j, -1
  %again = icmp slt i64 %inc, %dec
  br i1 %again, label %loop, label %exit
fail:
  call void @trap()
  unreachable
exit:
  ret void
}
declare void @trap()

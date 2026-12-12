; RUN: opt --cangjie-pipeline -passes=irce -verify-each -S %s | FileCheck %s
; RUN: sed 's/%carry = phi i64 \[ 1/%carry = phi i64 [ 0/' %s | opt --cangjie-pipeline -passes=irce -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/add i64 %j, 1/add i64 %j, 2/' %s | opt --cangjie-pipeline -passes=irce -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/eq i64 %j, 64/eq i64 %j, 9223372036854775807/' %s | opt --cangjie-pipeline -passes=irce -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/\[ %inc, %inner \]/[ %i, %inner ]/' %s | opt --cangjie-pipeline -passes=irce -S | FileCheck %s --check-prefix=KEEP
;
; The inner loop takes one iteration when it resumes at the new outer
; index. At INT_MAX a signed comparison of the wrapped increment fails.
; CHECK-LABEL: @walk(
; CHECK: call void @visit
; CHECK: br i1 true, label %latch, label %inner
; KEEP-LABEL: @walk(
; KEEP: br i1 %finished, label %latch, label %inner
define void @walk() gc "cangjie" {
entry:
  br label %outer

outer:
  %j = phi i64 [ 1, %entry ], [ %next, %latch ]
  %carry = phi i64 [ 1, %entry ], [ %resume, %latch ]
  br label %inner

inner:
  %i = phi i64 [ %carry, %outer ], [ %inc, %inner ]
  call void @visit(i64 %i)
  %inc = add i64 %i, 1
  %finished = icmp sgt i64 %inc, %j
  br i1 %finished, label %latch, label %inner

latch:
  %resume = phi i64 [ %inc, %inner ]
  %next = add i64 %j, 1
  %done = icmp eq i64 %j, 64
  br i1 %done, label %exit, label %outer

exit:
  ret void
}
declare void @visit(i64)

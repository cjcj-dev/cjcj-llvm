; REQUIRES: x86-registered-target
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -unroll-runtime=false -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/load double/load volatile double/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-unroll -S | FileCheck %s --check-prefix=KEEP

; CHECK-LABEL: @ordered(
; CHECK: [[A:%.*]] = fdiv double
; CHECK: [[S:%.*]] = fadd double {{.*}}, [[A]]
; CHECK: [[B:%.*]] = fdiv double
; CHECK: fadd double [[S]], [[B]]
; CHECK: fdiv double
; KEEP-LABEL: @ordered(
; KEEP: fdiv double
; KEEP-NOT: fdiv double
; KEEP: ret double
define double @ordered(ptr %p, i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %acc = phi double [ 0.0, %entry ], [ %sum, %loop ]
  %ptr = getelementptr inbounds double, ptr %p, i64 %i
  %v = load double, ptr %ptr
  %next = add nuw i64 %i, 1
  %d = sitofp i64 %next to double
  %q = fdiv double %v, %d
  %sum = fadd double %acc, %q
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret double %sum
}

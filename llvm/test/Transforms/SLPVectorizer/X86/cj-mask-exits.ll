; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes='slp-vectorizer,simplifycfg,verify<loops>,verify<domtree>' -verify-each -S %s | FileCheck %s
; RUN: sed 's/; STORE //' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=slp-vectorizer -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/\[ 3, %%set.b \]/[ 1, %%set.b ]/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=slp-vectorizer -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/; EXTRA //' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=slp-vectorizer -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/gc "cangjie"/strictfp gc "cangjie"/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=slp-vectorizer -S | FileCheck %s --check-prefix=KEEP

; CHECK-LABEL: @until_both(
; CHECK: phi <2 x double>
; CHECK: fmul <2 x double>
; CHECK: fcmp ogt <2 x double>
; CHECK: freeze <2 x i1>
; CHECK: bitcast <2 x i1> {{.*}} to i2
; CHECK: or i8
; CHECK: icmp eq i8 {{.*}}, 3
; KEEP-LABEL: @until_both(
; KEEP: br i1 %hit.a, label %set.a, label %second
; KEEP: br i1 %hit.b, label %set.b, label %latch
define i8 @until_both(double %x, double %y, i64 %n, ptr %p) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %mask = phi i8 [ 0, %entry ], [ %result, %latch ]
  %a = phi double [ %x, %entry ], [ %an, %latch ]
  %b = phi double [ %y, %entry ], [ %bn, %latch ]
  %aa = fmul double %a, %a
  %at = fsub double %aa, %x
  %an = fmul double %at, %at
  %hit.a = fcmp ogt double %an, 8.0
  br i1 %hit.a, label %set.a, label %second
set.a:
  %ma = or i8 %mask, 2
  %done.a = icmp eq i8 %ma, 3
  br i1 %done.a, label %exit, label %second
second:
  %mid = phi i8 [ %ma, %set.a ], [ %mask, %loop ]
  ; STORE store double %b, ptr %p
  %bb = fmul double %b, %b
  %bt = fsub double %bb, %y
  %bn = fmul double %bt, %bt
  %hit.b = fcmp ogt double %bn, 8.0
  br i1 %hit.b, label %set.b, label %latch
set.b:
  %mb = or i8 %mid, 1
  %done.b = icmp eq i8 %mb, 3
  br i1 %done.b, label %exit, label %latch
latch:
  %result = phi i8 [ %mb, %set.b ], [ %mid, %second ]
  ; EXTRA %other = phi i8 [ 0, %set.b ], [ 1, %second ]
  %next = add i64 %i, 1
  %limit = icmp eq i64 %next, %n
  br i1 %limit, label %exit, label %loop
exit:
  %out = phi i8 [ 3, %set.a ], [ 3, %set.b ], [ %result, %latch ]
  ret i8 %out
}

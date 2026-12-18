; RUN: opt -passes=cj-simple-range-analysis -verify-each -S %s | FileCheck %s

; Double compares must not be reasoned about as if the compared value were an
; integer, must account for NaN on the false edge of an ordered compare, and
; must account for rounding in fadd chains.

declare void @a()
declare void @b()

; x > 0.0 does not imply x >= 1.0 (x = 0.5).
; CHECK-LABEL: @no_thread_non_integer(
; CHECK: br i1 %c0, label %t, label %exit
; CHECK-NOT: split
define void @no_thread_non_integer(double %x) {
entry:
  %c0 = fcmp ogt double %x, 0.000000e+00
  br i1 %c0, label %t, label %exit
t:
  %c1 = fcmp oge double %x, 1.000000e+00
  br i1 %c1, label %big, label %small
big:
  call void @a()
  br label %exit
small:
  call void @b()
  br label %exit
exit:
  ret void
}

; x < 1.0 does not imply x <= 0.0 (x = 0.5).
; CHECK-LABEL: @no_thread_non_integer_lt(
; CHECK: br i1 %c0, label %t, label %exit
; CHECK-NOT: split
define void @no_thread_non_integer_lt(double %x) {
entry:
  %c0 = fcmp olt double %x, 1.000000e+00
  br i1 %c0, label %t, label %exit
t:
  %c1 = fcmp ole double %x, 0.000000e+00
  br i1 %c1, label %big, label %small
big:
  call void @a()
  br label %exit
small:
  call void @b()
  br label %exit
exit:
  ret void
}

; The false edge of x < 1.0 is also taken for NaN, for which x >= 1.0 is false.
; CHECK-LABEL: @no_thread_nan(
; CHECK: br i1 %c0, label %exit, label %f
; CHECK-NOT: split
define void @no_thread_nan(double %x) {
entry:
  %c0 = fcmp olt double %x, 1.000000e+00
  br i1 %c0, label %exit, label %f
f:
  %c1 = fcmp oge double %x, 1.000000e+00
  br i1 %c1, label %big, label %small
big:
  call void @a()
  br label %exit
small:
  call void @b()
  br label %exit
exit:
  ret void
}

; The false edge of x == 3.0 is also taken for NaN, for which x != 3.0 (one)
; is false.
; CHECK-LABEL: @no_thread_nan_one(
; CHECK: br i1 %c0, label %exit, label %f
; CHECK-NOT: split
define void @no_thread_nan_one(double %x) {
entry:
  %c0 = fcmp oeq double %x, 3.000000e+00
  br i1 %c0, label %exit, label %f
f:
  %c1 = fcmp one double %x, 3.000000e+00
  br i1 %c1, label %big, label %small
big:
  call void @a()
  br label %exit
small:
  call void @b()
  br label %exit
exit:
  ret void
}

; x < 1.0 does not imply x + 1e9 < 1000000001.0: for x just below 1.0 the
; fadd rounds up to 1000000001.0.
; CHECK-LABEL: @no_thread_fadd_rounding(
; CHECK: br i1 %c0, label %t, label %exit
; CHECK-NOT: split
define void @no_thread_fadd_rounding(double %x) {
entry:
  %c0 = fcmp olt double %x, 1.000000e+00
  br i1 %c0, label %t, label %exit
t:
  %y = fadd double %x, 1.000000e+09
  %c1 = fcmp olt double %y, 1.000000001e+09
  br i1 %c1, label %big, label %small
big:
  call void @a()
  br label %exit
small:
  call void @b()
  br label %exit
exit:
  ret void
}

; x > 1.0 implies x >= 1.0 (and excludes NaN): thread to the true successor.
; CHECK-LABEL: @thread_true(
; CHECK: br i1 %c0, label %t.split, label %exit
; CHECK: t.split:
; CHECK-NEXT: br label %big
define void @thread_true(double %x) {
entry:
  %c0 = fcmp ogt double %x, 1.000000e+00
  br i1 %c0, label %t, label %exit
t:
  %c1 = fcmp oge double %x, 1.000000e+00
  br i1 %c1, label %big, label %small
big:
  call void @a()
  br label %exit
small:
  call void @b()
  br label %exit
exit:
  ret void
}

; !(x < 2.0) (x >= 2.0 or NaN) implies !(x < 1.0): thread to the false
; successor, which is also correct for NaN.
; CHECK-LABEL: @thread_false_after_false(
; CHECK: br i1 %c0, label %exit, label %f.split
; CHECK: f.split:
; CHECK-NEXT: br label %small
define void @thread_false_after_false(double %x) {
entry:
  %c0 = fcmp olt double %x, 2.000000e+00
  br i1 %c0, label %exit, label %f
f:
  %c1 = fcmp olt double %x, 1.000000e+00
  br i1 %c1, label %big, label %small
big:
  call void @a()
  br label %exit
small:
  call void @b()
  br label %exit
exit:
  ret void
}

; x >= 3.0 implies x - 1.0 >= 2.0 > 1.0 even with rounding: thread to the false
; successor of (x - 1.0) < 1.0.
; CHECK-LABEL: @thread_fadd_slack(
; CHECK: br i1 %c0, label %t.split, label %exit
; CHECK: t.split:
; CHECK: br label %small
define void @thread_fadd_slack(double %x) {
entry:
  %c0 = fcmp oge double %x, 3.000000e+00
  br i1 %c0, label %t, label %exit
t:
  %y = fadd double %x, -1.000000e+00
  %c1 = fcmp olt double %y, 1.000000e+00
  br i1 %c1, label %big, label %small
big:
  call void @a()
  br label %exit
small:
  call void @b()
  br label %exit
exit:
  ret void
}

; (x + 1.0) + -1.0 is not x: for x = 2^-60 it is 0.0, so x > 0.0 does not
; imply ((x + 1.0) + -1.0) > 0.0 even though the constants sum to zero.
; CHECK-LABEL: @no_thread_zero_sum_fadd_chain(
; CHECK: br i1 %c0, label %t, label %exit
; CHECK-NOT: split
define void @no_thread_zero_sum_fadd_chain(double %x) {
entry:
  %c0 = fcmp ogt double %x, 0.000000e+00
  br i1 %c0, label %t, label %exit
t:
  %y1 = fadd double %x, 1.000000e+00
  %y = fadd double %y1, -1.000000e+00
  %c1 = fcmp ogt double %y, 0.000000e+00
  br i1 %c1, label %big, label %small
big:
  call void @a()
  br label %exit
small:
  call void @b()
  br label %exit
exit:
  ret void
}

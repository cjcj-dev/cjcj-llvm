; RUN: opt -opaque-pointers -passes=cj-simple-opt -verify-each -S %s | FileCheck %s

; `for (i in 0..len-1)`: i <s len +nsw -1 with i >= 0 implies i <u len.
define i64 @sub_limit(i32 %x, i64 %len) {
; CHECK-LABEL: @sub_limit(
; CHECK: br i1 true, label %ok, label %oob
entry:
  %i = zext i32 %x to i64
  %lim = add nsw i64 %len, -1
  %g = icmp slt i64 %i, %lim
  br i1 %g, label %body, label %exit
body:
  %c = icmp ult i64 %i, %len
  br i1 %c, label %ok, label %oob
ok:
  ret i64 %i
oob:
  ret i64 -1
exit:
  ret i64 0
}

; Without a non-negative limit, the signed guard says nothing unsigned.
define i64 @sub_limit_unsigned_guard(i64 %i, i64 %len) {
; CHECK-LABEL: @sub_limit_unsigned_guard(
; CHECK: br i1 %c, label %ok, label %oob
entry:
  %lim = add nsw i64 %len, -1
  %g = icmp ult i64 %i, %lim
  br i1 %g, label %body, label %exit
body:
  %c = icmp ult i64 %i, %len
  br i1 %c, label %ok, label %oob
ok:
  ret i64 %i
oob:
  ret i64 -1
exit:
  ret i64 0
}

; A dominating `i >= 0` guard only proves non-negativity for a defined index.
; With %i = undef, `i <s len` and `i >=s 0` may both pass for len = 0, while
; `i <u 0` is always false: the check must stay.
define i64 @ce(i64 %i, i64 %len) {
; CHECK-LABEL: @ce(
; CHECK: br i1 %c, label %ok, label %oob
entry:
  %g = icmp slt i64 %i, %len
  br i1 %g, label %nonneg, label %exit
nonneg:
  %nn = icmp sge i64 %i, 0
  br i1 %nn, label %body, label %exit
body:
  %c = icmp ult i64 %i, %len
  br i1 %c, label %ok, label %oob
ok:
  ret i64 %i
oob:
  ret i64 -1
exit:
  ret i64 0
}

; The same shape folds once %i is noundef.
define i64 @ce_noundef(i64 noundef %i, i64 %len) {
; CHECK-LABEL: @ce_noundef(
; CHECK: br i1 true, label %ok, label %oob
entry:
  %g = icmp slt i64 %i, %len
  br i1 %g, label %nonneg, label %exit
nonneg:
  %nn = icmp sge i64 %i, 0
  br i1 %nn, label %body, label %exit
body:
  %c = icmp ult i64 %i, %len
  br i1 %c, label %ok, label %oob
ok:
  ret i64 %i
oob:
  ret i64 -1
exit:
  ret i64 0
}

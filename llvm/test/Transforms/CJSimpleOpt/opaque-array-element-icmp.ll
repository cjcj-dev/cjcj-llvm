; RUN: opt -opaque-pointers -passes=cj-simple-opt -S %s | FileCheck %s

%ArrayLayout.ints = type { i64, [0 x i64] }

define i1 @signed_element(ptr %array, i64 %i, i64 %limit) {
; CHECK-LABEL: @signed_element(
; CHECK: br i1 %in.range, label %yes, label %no
  %ptr = getelementptr %ArrayLayout.ints, ptr %array, i64 0, i32 1, i64 %i
  %value = load i64, ptr %ptr
  %less = icmp slt i64 %value, %limit
  br i1 %less, label %check, label %no
check:
  %bound = add nuw i64 %limit, 1
  %in.range = icmp ult i64 %value, %bound
  br i1 %in.range, label %yes, label %no
yes:
  ret i1 true
no:
  ret i1 false
}

define i1 @length_with_range(ptr %p, i64 %limit) {
; CHECK-LABEL: @length_with_range(
; CHECK: br i1 true, label %yes, label %no
  %value = load i64, ptr %p, !range !0
  %less = icmp slt i64 %value, %limit
  br i1 %less, label %check, label %no
check:
  %bound = add nuw i64 %limit, 1
  %in.range = icmp ult i64 %value, %bound
  br i1 %in.range, label %yes, label %no
yes:
  ret i1 true
no:
  ret i1 false
}

!0 = !{i64 0, i64 -9223372036854775808}

; Even a known nonnegative load cannot make a wrapping upper bound larger.
define i1 @wrapped_bound(ptr %p, i64 %limit) {
; CHECK-LABEL: @wrapped_bound(
; CHECK: br i1 %in.range, label %yes, label %no
  %value = load i64, ptr %p, !range !0
  %less = icmp ult i64 %value, %limit
  br i1 %less, label %check, label %no
check:
  %bound = add i64 %limit, 1
  %in.range = icmp ult i64 %value, %bound
  br i1 %in.range, label %yes, label %no
yes:
  ret i1 true
no:
  ret i1 false
}

; The merge is reachable via either outcome of the guard.
define i1 @merged_paths(ptr %p, i64 %limit) {
; CHECK-LABEL: @merged_paths(
; CHECK: br i1 %in.range, label %yes, label %no
  %value = load i64, ptr %p, !range !0
  %less = icmp slt i64 %value, %limit
  br i1 %less, label %check, label %other
other:
  br label %check
check:
  %bound = add nuw i64 %limit, 1
  %in.range = icmp ult i64 %value, %bound
  br i1 %in.range, label %yes, label %no
yes:
  ret i1 true
no:
  ret i1 false
}

; At idx = 100 the final check fails even if the guard's undef admits idx.
define i1 @test_limit_undef(i64 %idx) {
; CHECK-LABEL: @test_limit_undef(
; CHECK: br i1 %in.range, label %yes, label %no
  %less = icmp ult i64 %idx, undef
  br i1 %less, label %check, label %no
check:
  %in.range = icmp ult i64 %idx, 5
  br i1 %in.range, label %yes, label %no
yes:
  ret i1 true
no:
  ret i1 false
}

define i1 @test_select_undef_limit(i64 %idx, i1 %c) {
; CHECK-LABEL: @test_select_undef_limit(
; CHECK: br i1 %in.range, label %yes, label %no
  %limit = select i1 %c, i64 undef, i64 5
  %less = icmp ult i64 %idx, %limit
  br i1 %less, label %check, label %no
check:
  %in.range = icmp ult i64 %idx, 5
  br i1 %in.range, label %yes, label %no
yes:
  ret i1 true
no:
  ret i1 false
}

define i1 @test_phi_undef_limit(i64 %idx, i1 %c) {
; CHECK-LABEL: @test_phi_undef_limit(
; CHECK: br i1 %in.range, label %yes, label %no
  br i1 %c, label %a, label %b
a:
  br label %guard
b:
  br label %guard
guard:
  %limit = phi i64 [ undef, %a ], [ 5, %b ]
  %less = icmp ult i64 %idx, %limit
  br i1 %less, label %check, label %no
check:
  %in.range = icmp ult i64 %idx, 5
  br i1 %in.range, label %yes, label %no
yes:
  ret i1 true
no:
  ret i1 false
}

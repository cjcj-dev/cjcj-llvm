; RUN: opt -passes=cj-simple-range-analysis -verify-each -S < %s | FileCheck %s

; Wrapping subtraction on i8: (byte - 48) ugt 9 means byte is in
; {58..255, 0..47}, which STILL contains 46 ('.'). Must NOT fold (byte == 46).
; CHECK-LABEL: @sub_i8_ugt_keep_dot(
; CHECK-NOT: check_dot.split
; CHECK: br i1 %not_digit, label %check_dot, label %is_digit
; CHECK: check_dot:
; CHECK-NEXT: %is_dot = icmp eq i8 %byte, 46
; CHECK-NEXT: br i1 %is_dot, label %dot, label %other
define i32 @sub_i8_ugt_keep_dot(i8 %byte) {
entry:
  %d = sub i8 %byte, 48
  %not_digit = icmp ugt i8 %d, 9
  br i1 %not_digit, label %check_dot, label %is_digit

check_dot:
  %is_dot = icmp eq i8 %byte, 46
  br i1 %is_dot, label %dot, label %other

is_digit:
  ret i32 1

dot:
  ret i32 2

other:
  ret i32 0
}

; Positive control: (byte - 48) ugt 9 excludes {48..57}, so (byte == 50)
; MUST fold to false (bypassing check_two to other).
; CHECK-LABEL: @sub_i8_ugt_fold_digit(
; CHECK: br i1 %not_digit, label %check_two.split, label %is_digit
; CHECK: check_two.split:
; CHECK-NEXT: br label %other
define i32 @sub_i8_ugt_fold_digit(i8 %byte) {
entry:
  %d = sub i8 %byte, 48
  %not_digit = icmp ugt i8 %d, 9
  br i1 %not_digit, label %check_two, label %is_digit

check_two:
  %is_two = icmp eq i8 %byte, 50
  br i1 %is_two, label %two, label %other

is_digit:
  ret i32 1

two:
  ret i32 2

other:
  ret i32 0
}

; Equivalent add with -48 on i8: must also NOT fold (byte == 46).
; CHECK-LABEL: @add_i8_neg48_ugt_keep_dot(
; CHECK-NOT: check_dot.split
; CHECK: br i1 %not_digit, label %check_dot, label %is_digit
; CHECK: check_dot:
; CHECK-NEXT: %is_dot = icmp eq i8 %byte, 46
; CHECK-NEXT: br i1 %is_dot, label %dot, label %other
define i32 @add_i8_neg48_ugt_keep_dot(i8 %byte) {
entry:
  %d = add i8 %byte, -48
  %not_digit = icmp ugt i8 %d, 9
  br i1 %not_digit, label %check_dot, label %is_digit

check_dot:
  %is_dot = icmp eq i8 %byte, 46
  br i1 %is_dot, label %dot, label %other

is_digit:
  ret i32 1

dot:
  ret i32 2

other:
  ret i32 0
}

; Wrapping ule on i8: (x - 250) ule 9 means x is in {250..255, 0..3}, which
; contains 2. Must NOT fold (x == 2).
; CHECK-LABEL: @sub_i8_250_ule_keep_two(
; CHECK-NOT: check_two.split
; CHECK: br i1 %in_range, label %check_two, label %outside
; CHECK: check_two:
; CHECK-NEXT: %is_two = icmp eq i8 %x, 2
; CHECK-NEXT: br i1 %is_two, label %two, label %other
define i32 @sub_i8_250_ule_keep_two(i8 %x) {
entry:
  %d = sub i8 %x, 250
  %in_range = icmp ule i8 %d, 9
  br i1 %in_range, label %check_two, label %outside

check_two:
  %is_two = icmp eq i8 %x, 2
  br i1 %is_two, label %two, label %other

outside:
  ret i32 1

two:
  ret i32 2

other:
  ret i32 0
}

; Positive control for wrapping ule on i8: x == 10 is outside {250..255, 0..3},
; so it MUST fold to false.
; CHECK-LABEL: @sub_i8_250_ule_fold_ten(
; CHECK: br i1 %in_range, label %check_ten.split, label %outside
; CHECK: check_ten.split:
; CHECK-NEXT: br label %other
define i32 @sub_i8_250_ule_fold_ten(i8 %x) {
entry:
  %d = sub i8 %x, 250
  %in_range = icmp ule i8 %d, 9
  br i1 %in_range, label %check_ten, label %outside

check_ten:
  %is_ten = icmp eq i8 %x, 10
  br i1 %is_ten, label %ten, label %other

outside:
  ret i32 1

ten:
  ret i32 2

other:
  ret i32 0
}

; High-bit i8 constant: x ugt 200 implies x is in {201..255}, so x slt 0
; is always true in i8, and x == 210 must NOT fold.
; CHECK-LABEL: @high_bit_i8_ugt_200(
; CHECK: br i1 %gt200, label %check_neg.split, label %low
; CHECK: check_neg.split:
; CHECK-NEXT: br label %check_210
; CHECK: check_210:
; CHECK-NEXT: %is_210 = icmp eq i8 %x, -46
; CHECK-NEXT: br i1 %is_210, label %hit, label %miss
define i32 @high_bit_i8_ugt_200(i8 %x) {
entry:
  %gt200 = icmp ugt i8 %x, 200
  br i1 %gt200, label %check_neg, label %low

check_neg:
  %is_neg = icmp slt i8 %x, 0
  br i1 %is_neg, label %check_210, label %impossible

check_210:
  %is_210 = icmp eq i8 %x, 210
  br i1 %is_210, label %hit, label %miss

low:
  ret i32 0

impossible:
  ret i32 -1

hit:
  ret i32 1

miss:
  ret i32 2
}

; Signed i8 upper bound: x sgt 126 means x == 127 in i8 (exact bitwidth 8,
; not 64-bit!).
; CHECK-LABEL: @i8_sgt_126_exact_width(
; CHECK: br i1 %gt126, label %check_127.split, label %other
; CHECK: check_127.split:
; CHECK-NEXT: br label %is_127
define i32 @i8_sgt_126_exact_width(i8 %x) {
entry:
  %gt126 = icmp sgt i8 %x, 126
  br i1 %gt126, label %check_127, label %other

check_127:
  %eq127 = icmp eq i8 %x, 127
  br i1 %eq127, label %is_127, label %other

is_127:
  ret i32 1

other:
  ret i32 0
}

; Folding chained integer adds must drop nsw/nuw flags because the folded
; constant can wrap even when intermediate operations did not.
; CHECK-LABEL: @fold_chain_drops_wrap_flags(
; CHECK: %{{.*}} = add i8 %x, -56
; CHECK-NOT: add nsw
; CHECK-NOT: add nuw
define i8 @fold_chain_drops_wrap_flags(i8 %x) {
entry:
  %a = add nsw nuw i8 %x, 100
  %b = add nsw nuw i8 %a, 100
  ret i8 %b
}

; When an FP chain early-stops at int32 overflow on an instruction (%a1) that
; is itself folded in DeadFPInsts, resolving replacements before erasing must
; never dereference an erased base instruction.
; CHECK-LABEL: @fp_overflow_chain_no_dangling_base(
; CHECK: [[A1:%.*]] = fadd double %x, 2.000000e+00
; CHECK: %b = fadd double [[A1]], 0x41DFFFFFFFC00000
; CHECK: [[C:%.*]] = fadd double [[A1]], 0x41DFFFFFFFC00000
; CHECK: ret double [[C]]
define double @fp_overflow_chain_no_dangling_base(double %x) {
entry:
  %a0 = fadd double %x, 1.000000e+00
  %a1 = fadd double %a0, 1.000000e+00
  %b = fadd double %a1, 0x41DFFFFFFFC00000
  %c = fadd double %b, 0.000000e+00
  ret double %c
}

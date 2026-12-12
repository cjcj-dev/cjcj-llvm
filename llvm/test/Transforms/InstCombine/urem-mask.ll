; RUN: opt -passes=instcombine -S < %s | FileCheck %s

define i64 @one_bit_divisor(i64 %x, i64 %y) {
; CHECK-LABEL: @one_bit_divisor(
; CHECK: %bit = and i64 %y, 1
; CHECK-NEXT: [[R:%.*]] = urem i64 %x, 3
; CHECK-NEXT: [[M:%.*]] = and i64 [[R]], 2
; CHECK-NEXT: [[ZERO:%.*]] = icmp eq i64 %bit, 0
; CHECK-NEXT: [[V:%.*]] = select i1 [[ZERO]], i64 0, i64 [[M]]
; CHECK-NEXT: ret i64 [[V]]
  %bit = and i64 %y, 1
  %d = or i64 %bit, 2
  %r = urem i64 %x, %d
  %masked = and i64 %r, 14
  ret i64 %masked
}

define i32 @bounded_divisor(i32 %x, i32 %y) {
; CHECK-LABEL: @bounded_divisor(
; CHECK: %d = and i32 %y, 9
; CHECK-NEXT: [[R:%.*]] = urem i32 %x, 9
; CHECK-NEXT: [[M:%.*]] = and i32 [[R]], 8
; CHECK-NEXT: [[MAX:%.*]] = icmp eq i32 %d, 9
; CHECK-NEXT: [[V:%.*]] = select i1 [[MAX]], i32 [[M]], i32 0
; CHECK-NEXT: ret i32 [[V]]
  %d = and i32 %y, 9
  %r = urem i32 %x, %d
  %masked = and i32 %r, 8
  ret i32 %masked
}

define i32 @small_divisor(i32 %x, i32 %y) {
; CHECK-LABEL: @small_divisor(
; CHECK-NEXT: ret i32 0
  %d = and i32 %y, 7
  %r = urem i32 %x, %d
  %masked = and i32 %r, 8
  ret i32 %masked
}

define i32 @size(i32 %x, i32 %y) optsize {
; CHECK-LABEL: @size(
; CHECK: %r = urem i32 %x, %d
; CHECK: ret i32
  %d = and i32 %y, 9
  %r = urem i32 %x, %d
  %masked = and i32 %r, 8
  ret i32 %masked
}

define i32 @larger_divisor(i32 %x, i32 %y) {
; CHECK-LABEL: @larger_divisor(
; CHECK: %r = urem i32 %x, %d
; CHECK: ret i32
  %d = and i32 %y, 11
  %r = urem i32 %x, %d
  %masked = and i32 %r, 8
  ret i32 %masked
}

define i32 @lower_bits_used(i32 %x, i32 %y) {
; CHECK-LABEL: @lower_bits_used(
; CHECK: %r = urem i32 %x, %d
; CHECK: ret i32
  %d = and i32 %y, 9
  %r = urem i32 %x, %d
  %masked = and i32 %r, 4
  ret i32 %masked
}

define i32 @shared_rem(i32 %x, i32 %y) {
; CHECK-LABEL: @shared_rem(
; CHECK: %r = urem i32 %x, %d
; CHECK-NOT: urem
; CHECK: ret i32
  %d = and i32 %y, 9
  %r = urem i32 %x, %d
  %masked = and i32 %r, 8
  %sum = add i32 %r, %masked
  ret i32 %sum
}

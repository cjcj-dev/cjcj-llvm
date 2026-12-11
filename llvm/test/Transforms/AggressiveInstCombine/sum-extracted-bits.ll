; REQUIRES: x86-registered-target
; RUN: opt -mtriple=x86_64 -mattr=+popcnt -passes=aggressive-instcombine,instcombine -S %s | FileCheck %s
; RUN: opt -mtriple=x86_64 -mattr=-popcnt -passes=aggressive-instcombine,instcombine -S %s | FileCheck %s --check-prefix=SOFT

define i32 @low_byte(i32 %x) {
; SOFT-LABEL: @low_byte(
; SOFT-NOT: @llvm.ctpop
; SOFT: ret i32
; CHECK-LABEL: @low_byte(
; CHECK: trunc i32 %x to i8
; CHECK: call i8 @llvm.ctpop.i8(
; CHECK: zext i8
; CHECK: ret i32
  %b0 = and i32 %x, 1
  %s1 = lshr i32 %x, 1
  %b1 = and i32 %s1, 1
  %n1 = add i32 %b0, %b1
  %s2 = lshr i32 %x, 2
  %b2 = and i32 %s2, 1
  %n2 = add i32 %n1, %b2
  %s3 = lshr i32 %x, 3
  %b3 = and i32 %s3, 1
  %n3 = add i32 %n2, %b3
  %s4 = lshr i32 %x, 4
  %b4 = and i32 %s4, 1
  %n4 = add i32 %n3, %b4
  %s5 = lshr i32 %x, 5
  %b5 = and i32 %s5, 1
  %n5 = add i32 %n4, %b5
  %s6 = lshr i32 %x, 6
  %b6 = and i32 %s6, 1
  %n6 = add i32 %n5, %b6
  %s7 = lshr i32 %x, 7
  %b7 = and i32 %s7, 1
  %n7 = add i32 %n6, %b7
  ret i32 %n7
}

define i32 @sparse_bits(i32 %x) {
; CHECK-LABEL: @sparse_bits(
; CHECK: and i16 {{.*}}, 17513
; CHECK: call i16 @llvm.ctpop.i16(
; CHECK: ret i32
  %b0 = and i32 %x, 1
  %s1 = lshr i32 %x, 3
  %b1 = and i32 %s1, 1
  %n1 = add i32 %b0, %b1
  %s2 = lshr i32 %x, 5
  %b2 = and i32 %s2, 1
  %n2 = add i32 %n1, %b2
  %s3 = lshr i32 %x, 6
  %b3 = and i32 %s3, 1
  %n3 = add i32 %n2, %b3
  %s4 = lshr i32 %x, 10
  %b4 = and i32 %s4, 1
  %n4 = add i32 %n3, %b4
  %s5 = lshr i32 %x, 14
  %b5 = and i32 %s5, 1
  %n5 = add i32 %n4, %b5
  ret i32 %n5
}

define i32 @distinct_sources(i32 %x, i32 %y) {
; CHECK-LABEL: @distinct_sources(
; CHECK-NOT: @llvm.ctpop
; CHECK: ret i32
  %b0 = and i32 %x, 1
  %s1 = lshr i32 %x, 1
  %b1 = and i32 %s1, 1
  %n1 = add i32 %b0, %b1
  %s2 = lshr i32 %x, 2
  %b2 = and i32 %s2, 1
  %n2 = add i32 %n1, %b2
  %s3 = lshr i32 %y, 3
  %b3 = and i32 %s3, 1
  %n3 = add i32 %n2, %b3
  %s4 = lshr i32 %y, 4
  %b4 = and i32 %s4, 1
  %n4 = add i32 %n3, %b4
  %s5 = lshr i32 %y, 5
  %b5 = and i32 %s5, 1
  %n5 = add i32 %n4, %b5
  ret i32 %n5
}

define i32 @repeated_bit(i32 %x) {
; CHECK-LABEL: @repeated_bit(
; CHECK-NOT: @llvm.ctpop
; CHECK: ret i32
  %b0 = and i32 %x, 1
  %s1 = lshr i32 %x, 2
  %b1 = and i32 %s1, 1
  %n1 = add i32 %b0, %b1
  %s2 = lshr i32 %x, 4
  %b2 = and i32 %s2, 1
  %n2 = add i32 %n1, %b2
  %s3 = lshr i32 %x, 6
  %b3 = and i32 %s3, 1
  %n3 = add i32 %n2, %b3
  %s4 = lshr i32 %x, 8
  %b4 = and i32 %s4, 1
  %n4 = add i32 %n3, %b4
  %s5 = lshr i32 %x, 2
  %b5 = and i32 %s5, 1
  %n5 = add i32 %n4, %b5
  ret i32 %n5
}


; RUN: opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=32 -S %s | FileCheck %s --check-prefix=IN
; RUN: sed 's/i32 2000/i32 1/' %s | opt -passes='cgscc(inline)' --cangjie-pipeline -inline-threshold=32 -S | FileCheck %s --check-prefix=OUT
; Unrolled checked arithmetic shares one exception block, like Record.<init>.
; The caller still executes each checked add after inlining.
declare {i32, i1} @llvm.sadd.with.overflow.i32(i32, i32)
declare void @rt$CreateOverflowException_msg.cold.test() cold noreturn

define i32 @checked(i32 %x, i32 %step) gc "cangjie" {
b0:
  %t0 = call {i32, i1} @llvm.sadd.with.overflow.i32(i32 %x, i32 %step)
  %bad0 = extractvalue {i32, i1} %t0, 1
  %v0 = extractvalue {i32, i1} %t0, 0
  br i1 %bad0, label %throw, label %b1, !prof !0
b1:
  %t1 = call {i32, i1} @llvm.sadd.with.overflow.i32(i32 %v0, i32 %step)
  %bad1 = extractvalue {i32, i1} %t1, 1
  %v1 = extractvalue {i32, i1} %t1, 0
  br i1 %bad1, label %throw, label %b2, !prof !0
b2:
  %t2 = call {i32, i1} @llvm.sadd.with.overflow.i32(i32 %v1, i32 %step)
  %bad2 = extractvalue {i32, i1} %t2, 1
  %v2 = extractvalue {i32, i1} %t2, 0
  br i1 %bad2, label %throw, label %b3, !prof !0
b3:
  %t3 = call {i32, i1} @llvm.sadd.with.overflow.i32(i32 %v2, i32 %step)
  %bad3 = extractvalue {i32, i1} %t3, 1
  %v3 = extractvalue {i32, i1} %t3, 0
  br i1 %bad3, label %throw, label %b4, !prof !0
b4:
  %t4 = call {i32, i1} @llvm.sadd.with.overflow.i32(i32 %v3, i32 %step)
  %bad4 = extractvalue {i32, i1} %t4, 1
  %v4 = extractvalue {i32, i1} %t4, 0
  br i1 %bad4, label %throw, label %b5, !prof !0
b5:
  %t5 = call {i32, i1} @llvm.sadd.with.overflow.i32(i32 %v4, i32 %step)
  %bad5 = extractvalue {i32, i1} %t5, 1
  %v5 = extractvalue {i32, i1} %t5, 0
  br i1 %bad5, label %throw, label %b6, !prof !0
b6:
  %t6 = call {i32, i1} @llvm.sadd.with.overflow.i32(i32 %v5, i32 %step)
  %bad6 = extractvalue {i32, i1} %t6, 1
  %v6 = extractvalue {i32, i1} %t6, 0
  br i1 %bad6, label %throw, label %b7, !prof !0
b7:
  %t7 = call {i32, i1} @llvm.sadd.with.overflow.i32(i32 %v6, i32 %step)
  %bad7 = extractvalue {i32, i1} %t7, 1
  %v7 = extractvalue {i32, i1} %t7, 0
  br i1 %bad7, label %throw, label %b8, !prof !0
b8:
  ret i32 %v7
throw:
  call void @rt$CreateOverflowException_msg.cold.test()
  unreachable
}
; IN-LABEL: define i32 @caller(
; IN-NOT: call i32 @checked(
; IN: call { i32, i1 } @llvm.sadd.with.overflow.i32
; IN: call void @"rt$CreateOverflowException_msg.cold.test"
; OUT-LABEL: define i32 @caller(
; OUT: call i32 @checked(
define i32 @caller(i32 %a, i32 %b) gc "cangjie" {
  %r = call i32 @checked(i32 %a, i32 %b)
  ret i32 %r
}
!0 = !{!"branch_weights", i32 1, i32 2000}

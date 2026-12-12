; RUN: opt -passes=instcombine -S < %s | FileCheck %s

define i64 @growing_divisor(i1 %cond) {
; CHECK-LABEL: @growing_divisor(
; CHECK-NOT: srem
; CHECK: ret i64 %i
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %inc, %latch ]
  %f = phi double [ %sum, %latch ], [ 1.5, %entry ]
  %d = fptosi double %f to i64
  %r = srem i64 %i, %d
  br label %latch
latch:
  %step = select i1 %cond, double 1.0, double 2.5
  %sum = fadd double %f, %step
  %inc = add i64 %i, 1
  %done = icmp eq i64 %inc, 1000
  br i1 %done, label %exit, label %loop
exit:
  ret i64 %r
}

define i32 @exact_bound() {
; CHECK-LABEL: @exact_bound(
; CHECK-NOT: udiv
; CHECK: ret i32 0
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %inc, %loop ]
  %f = phi float [ 1.0, %entry ], [ %sum, %loop ]
  %d = fptoui float %f to i32
  %q = udiv i32 %i, %d
  %sum = fadd float %f, 1.0
  %inc = add i32 %i, 1
  %more = icmp ne i32 %inc, 16777216
  br i1 %more, label %loop, label %exit
exit:
  ret i32 %q
}

; At 2^24, adding one to a float rounds back to the same value.
define i32 @rounding() {
; CHECK-LABEL: @rounding(
; CHECK: urem i32 %i, %d
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %inc, %loop ]
  %f = phi float [ 1.0, %entry ], [ %sum, %loop ]
  %d = fptoui float %f to i32
  %r = urem i32 %i, %d
  %sum = fadd float %f, 1.0
  %inc = add i32 %i, 1
  %more = icmp ne i32 %inc, 16777217
  br i1 %more, label %loop, label %exit
exit:
  ret i32 %r
}

define i32 @small_step(i1 %cond) {
; CHECK-LABEL: @small_step(
; CHECK: sdiv i32 %i, %d
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %inc, %loop ]
  %f = phi float [ 1.0, %entry ], [ %sum, %loop ]
  %d = fptosi float %f to i32
  %q = sdiv i32 %i, %d
  %step = select i1 %cond, float 0.5, float 1.0
  %sum = fadd float %f, %step
  %inc = add i32 %i, 1
  %more = icmp ne i32 %inc, 200
  br i1 %more, label %loop, label %exit
exit:
  ret i32 %q
}

define i32 @wrong_edge() {
; CHECK-LABEL: @wrong_edge(
; CHECK: srem i32 %i, %d
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %inc, %loop ]
  %f = phi float [ 1.0, %entry ], [ %sum, %loop ]
  %d = fptosi float %f to i32
  %r = srem i32 %i, %d
  %sum = fadd float %f, 1.0
  %inc = add i32 %i, 1
  %done = icmp eq i32 %inc, 1
  br i1 %done, label %loop, label %exit
exit:
  ret i32 %r
}

; At i = 2 the unsigned conversion produces -1 as a signed divisor.
define i8 @signed_use_of_unsigned_cast() {
; CHECK-LABEL: @signed_use_of_unsigned_cast(
; CHECK: srem i8 %i, %d
entry:
  br label %loop
loop:
  %i = phi i8 [ 0, %entry ], [ %inc, %loop ]
  %f = phi float [ 253.0, %entry ], [ %sum, %loop ]
  %d = fptoui float %f to i8
  %r = srem i8 %i, %d
  %sum = fadd float %f, 1.0
  %inc = add i8 %i, 1
  %more = icmp ne i8 %inc, 3
  br i1 %more, label %loop, label %exit
exit:
  ret i8 %r
}

define i32 @faster_counter() {
; CHECK-LABEL: @faster_counter(
; CHECK: srem i32 %i, %d
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %inc, %loop ]
  %f = phi float [ 1.0, %entry ], [ %sum, %loop ]
  %d = fptosi float %f to i32
  %r = srem i32 %i, %d
  %sum = fadd float %f, 1.0
  %inc = add i32 %i, 2
  %more = icmp ne i32 %inc, 100
  br i1 %more, label %loop, label %exit
exit:
  ret i32 %r
}

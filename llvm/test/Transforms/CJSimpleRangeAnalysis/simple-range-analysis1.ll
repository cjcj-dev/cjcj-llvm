; RUN: opt -passes=cj-simple-range-analysis -S < %s | FileCheck %s

; CHECK: bb2.i:
; CHECK-NEXT: %1 = fadd double %n, -4.000000e+00
; CHECK-NEXT: %2 = call fastcc i64 @_ZN7default3fibEd(double %1)
; CHECK-NEXT: %3 = fadd double %n, -3.000000e+00
; CHECK-NEXT: %4 = call fastcc i64 @_ZN7default3fibEd(double %3)
; CHECK-NEXT: %5 = add i64 %2, %4
; CHECK-NEXT: br label %_ZN7default3fibEd.exit.split

; CHECK: _ZN7default3fibEd.exit.split:
; CHECK-NEXT: br label %bb2.i4

; CHECK: _ZN7default3fibEd.exit:
; CHECK-NEXT: %common.ret.op.i = phi i64 [ 1, %bb2 ]
; CHECK-NEXT: %6 = fadd double %n, -1.000000e+00
; CHECK-NEXT: %fcmpolt.i2 = fcmp olt double %6, 2.000000e+00
; CHECK-NEXT: br i1 %fcmpolt.i2, label %_ZN7default3fibEd.exit5, label %bb2.i4.split

; CHECK: bb2.i4.split:
; CHECK-NEXT: br label %_ZN7default3fibEd.exit.i

; CHECK: bb2.i4:
; CHECK-NEXT: %common.ret.op.i1 = phi i64 [ %5, %_ZN7default3fibEd.exit.split ]
; CHECK-NEXT: %7 = fadd double %n, -3.000000e+00
; CHECK-NEXT: %fcmpolt.i.i = fcmp olt double %7, 2.000000e+00
; CHECK-NEXT: br i1 %fcmpolt.i.i, label %_ZN7default3fibEd.exit.i, label %bb2.i.i

; CHECK: bb2.i.i:
; CHECK-NEXT: %8 = fadd double %n, -5.000000e+00
; CHECK-NEXT: %9 = call fastcc i64 @_ZN7default3fibEd(double %8)
; CHECK-NEXT: %10 = fadd double %n, -4.000000e+00
; CHECK-NEXT: %11 = call fastcc i64 @_ZN7default3fibEd(double %10)
; CHECK-NEXT: %12 = add i64 %9, %11
; CHECK-NEXT: br label %_ZN7default3fibEd.exit.i

; CHECK: _ZN7default3fibEd.exit.i:
; CHECK-NEXT: %common.ret.op.i13 = phi i64 [ %common.ret.op.i1, %bb2.i.i ], [ %common.ret.op.i1, %bb2.i4 ], [ %common.ret.op.i, %bb2.i4.split ]
; CHECK-NEXT: %common.ret.op.i.i = phi i64 [ %12, %bb2.i.i ], [ 1, %bb2.i4 ], [ 1, %bb2.i4.split ]
; CHECK-NEXT: %13 = fadd double %n, -2.000000e+00
; CHECK-NEXT: %14 = call fastcc i64 @_ZN7default3fibEd(double %13)
; CHECK-NEXT: %15 = add i64 %common.ret.op.i.i, %14
; CHECK-NEXT: br label %_ZN7default3fibEd.exit5

; CHECK: _ZN7default3fibEd.exit5:
; CHECK-NEXT: %common.ret.op.i2 = phi i64 [ %common.ret.op.i13, %_ZN7default3fibEd.exit.i ], [ %common.ret.op.i, %_ZN7default3fibEd.exit ]
; CHECK-NEXT: %common.ret.op.i3 = phi i64 [ %15, %_ZN7default3fibEd.exit.i ], [ 1, %_ZN7default3fibEd.exit ]
; CHECK-NEXT: %16 = add i64 %common.ret.op.i2, %common.ret.op.i3
; CHECK-NEXT: br label %common.ret
define internal fastcc i64 @_ZN7default3fibEd(double %n) {
bb0:
  %fcmpolt = fcmp olt double %n, 2.000000e+00
  br i1 %fcmpolt, label %common.ret, label %bb2

common.ret:                                       ; preds = %bb0, %_ZN7default3fibEd.exit5
  %common.ret.op = phi i64 [ %16, %_ZN7default3fibEd.exit5 ], [ 1, %bb0 ]
  ret i64 %common.ret.op

bb2:                                              ; preds = %bb0
  %0 = fadd double %n, -2.000000e+00
  %fcmpolt.i = fcmp olt double %0, 2.000000e+00
  br i1 %fcmpolt.i, label %_ZN7default3fibEd.exit, label %bb2.i

bb2.i:                                            ; preds = %bb2
  %1 = fadd double %0, -2.000000e+00
  %2 = call fastcc i64 @_ZN7default3fibEd(double %1)
  %3 = fadd double %0, -1.000000e+00
  %4 = call fastcc i64 @_ZN7default3fibEd(double %3)
  %5 = add i64 %2, %4
  br label %_ZN7default3fibEd.exit

_ZN7default3fibEd.exit:                           ; preds = %bb2, %bb2.i
  %common.ret.op.i = phi i64 [ %5, %bb2.i ], [ 1, %bb2 ]
  %6 = fadd double %n, -1.000000e+00
  %fcmpolt.i2 = fcmp olt double %6, 2.000000e+00
  br i1 %fcmpolt.i2, label %_ZN7default3fibEd.exit5, label %bb2.i4

bb2.i4:                                           ; preds = %_ZN7default3fibEd.exit
  %7 = fadd double %6, -2.000000e+00
  %fcmpolt.i.i = fcmp olt double %7, 2.000000e+00
  br i1 %fcmpolt.i.i, label %_ZN7default3fibEd.exit.i, label %bb2.i.i

bb2.i.i:                                          ; preds = %bb2.i4
  %8 = fadd double %7, -2.000000e+00
  %9 = call fastcc i64 @_ZN7default3fibEd(double %8)
  %10 = fadd double %7, -1.000000e+00
  %11 = call fastcc i64 @_ZN7default3fibEd(double %10)
  %12 = add i64 %9, %11
  br label %_ZN7default3fibEd.exit.i

_ZN7default3fibEd.exit.i:                         ; preds = %bb2.i.i, %bb2.i4
  %common.ret.op.i.i = phi i64 [ %12, %bb2.i.i ], [ 1, %bb2.i4 ]
  %13 = fadd double %6, -1.000000e+00
  %14 = call fastcc i64 @_ZN7default3fibEd(double %13)
  %15 = add i64 %common.ret.op.i.i, %14
  br label %_ZN7default3fibEd.exit5

_ZN7default3fibEd.exit5:                          ; preds = %_ZN7default3fibEd.exit, %_ZN7default3fibEd.exit.i
  %common.ret.op.i3 = phi i64 [ %15, %_ZN7default3fibEd.exit.i ], [ 1, %_ZN7default3fibEd.exit ]
  %16 = add i64 %common.ret.op.i, %common.ret.op.i3
  br label %common.ret
}

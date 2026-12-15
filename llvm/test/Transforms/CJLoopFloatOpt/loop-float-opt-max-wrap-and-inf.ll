; RUN: opt -passes='cj-loop-float-opt,verify' -S < %s | FileCheck %s

; Regression tests for CJLoopFloatOpt:
; 1. Unknown i64 icmp eq loop has SCEV ConstantMax = 2^64-1; +1 must not wrap
;    to 0 and strip the fptosi overflow check.
; 2. Variable-bound doubling float loop must not hang checkFPInfinity or
;    miscompile by replacing the post-loop result with +inf.

declare void @"CJ_MCC_ThrowException"() gc "cangjie"
declare void @"CJ_MCC_ThrowArithmeticException"() gc "cangjie"
declare i64 @llvm.cj.get.fp.state.i64(i64)
declare void @"_ZN8std$core7printlnEd"(double) gc "cangjie"

define void @"eq_full_range_no_wrap"(i64 %limit) gc "cangjie" {
; CHECK-LABEL: define void @eq_full_range_no_wrap(
; CHECK:       %fptosi1 = fptosi double %f3.013 to i64
; CHECK:       br i1 %cmp1, label %normal1, label %fp.convert.exception, !cj.fp.convert.check !0
bb6:
  br label %bb11

bb11:                                             ; preds = %bb6, %divEnd
  %f3.013 = phi double [ 1.000000e+00, %bb6 ], [ %f3.1, %divEnd ]
  %.0612 = phi i64 [ 0, %bb6 ], [ %and1, %divEnd ]
  %and1 = add i64 %.0612, 1
  %fptosi1 = fptosi double %f3.013 to i64
  %fpstate1 = tail call i64 @llvm.cj.get.fp.state.i64(i64 %fptosi1)
  %and2 = and i64 %fpstate1, 1
  %cmp1 = icmp eq i64 %and2, 0
  br i1 %cmp1, label %normal1, label %fp.convert.exception, !cj.fp.convert.check !0

fp.convert.exception:                             ; preds = %bb11
  tail call void @CJ_MCC_ThrowException()
  unreachable

normal1:                                          ; preds = %bb11
  %divisor_is_0 = icmp eq i64 %fptosi1, 0
  br i1 %divisor_is_0, label %div.divisorIs0, label %divEnd

div.divisorIs0:                                   ; preds = %normal1
  tail call void @CJ_MCC_ThrowArithmeticException()
  unreachable

divEnd:                                           ; preds = %normal1
  %icmpeq = icmp eq i64 %fptosi1, 0
  %f3.1.v = select i1 %icmpeq, double 1.000000e+00, double 2.000000e+00
  %f3.1 = fadd double %f3.013, %f3.1.v
  %exitcond.not = icmp eq i64 %and1, %limit
  br i1 %exitcond.not, label %bb10, label %bb11

bb10:                                             ; preds = %divEnd
  ret void
}

define void @"var_bound_double_no_inf_or_hang"(i64 %n) gc "cangjie" {
; CHECK-LABEL: define void @var_bound_double_no_inf_or_hang(
; CHECK-NOT:   double 0x7FF0000000000000
; CHECK:       call void @"_ZN8std$core7printlnEd"(double %f3.1)
bb59:
  br label %bb64

bb64:                                             ; preds = %bb59, %bb64
  %0 = phi i64 [ 0, %bb59 ], [ %1, %bb64 ]
  %f3.04 = phi double [ 1.000000e+00, %bb59 ], [ %f3.1, %bb64 ]
  %1 = add nuw nsw i64 %0, 1
  %and5 = and i64 %0, 1
  %icmpeq = icmp eq i64 %and5, 0
  %2 = fmul double %f3.04, 2.000000e+00
  %f3.0.pn = select i1 %icmpeq, double %f3.04, double %2
  %f3.1 = fadd double %f3.04, %f3.0.pn
  %keep = icmp slt i64 %1, %n
  br i1 %keep, label %bb64, label %bb63

bb63:                                             ; preds = %bb64
  call void @"_ZN8std$core7printlnEd"(double %f3.1)
  ret void
}

!0 = !{!"fp.convert.exception"}

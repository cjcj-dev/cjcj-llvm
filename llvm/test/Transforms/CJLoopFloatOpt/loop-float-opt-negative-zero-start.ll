; RUN: opt -passes='cj-loop-float-opt,verify' -S < %s | FileCheck %s

; CJLoopFloatOpt rewrites an integral double induction into an i64 PHI and
; feeds double users through sitofp. sitofp never yields -0.0, so a loop that
; starts at -0.0 and keeps it with a zero step must not be rewritten: the
; original fsub/fadd result is -0.0, the rewritten one would be +0.0.

declare i64 @llvm.fptosi.sat.i64.f64(double)
declare void @sink_i64(i64)
declare void @sink_f64(double)

; -0.0 - 0.0 == -0.0 on every iteration.
define void @negzero_start_fsub_zero() {
; CHECK-LABEL: define void @negzero_start_fsub_zero()
; CHECK-NOT:   = phi i64 [ 0, %entry ], [ %{{[0-9]+}}, %loop ]
; CHECK:       %fp = phi double [ -0.000000e+00, %entry ], [ %next, %loop ]
; CHECK:       %sat = call i64 @llvm.fptosi.sat.i64.f64(double %fp)
; CHECK:       %next = fsub double %fp, 0.000000e+00
; CHECK-NOT:   sitofp
; CHECK:       call void @sink_f64(double %next)
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ -0.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i64 @llvm.fptosi.sat.i64.f64(double %fp)
  call void @sink_i64(i64 %sat)
  %next = fsub double %fp, 0.000000e+00
  call void @sink_f64(double %next)
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 4
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

; -0.0 + -0.0 == -0.0 on every iteration.
define void @negzero_start_fadd_negzero() {
; CHECK-LABEL: define void @negzero_start_fadd_negzero()
; CHECK-NOT:   = phi i64 [ 0, %entry ], [ %{{[0-9]+}}, %loop ]
; CHECK:       %fp = phi double [ -0.000000e+00, %entry ], [ %next, %loop ]
; CHECK:       %next = fadd double %fp, -0.000000e+00
; CHECK-NOT:   sitofp
; CHECK:       call void @sink_f64(double %next)
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ -0.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i64 @llvm.fptosi.sat.i64.f64(double %fp)
  call void @sink_i64(i64 %sat)
  %next = fadd double %fp, -0.000000e+00
  call void @sink_f64(double %next)
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 4
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

; Select step with a zero arm: -0.0 is kept until the 1.0 arm is taken.
define void @negzero_start_select_zero_arm(i1 %c) {
; CHECK-LABEL: define void @negzero_start_select_zero_arm(i1 %c)
; CHECK-NOT:   = phi i64 [ 0, %entry ], [ %{{[0-9]+}}, %loop ]
; CHECK:       %fp = phi double [ -0.000000e+00, %entry ], [ %next, %loop ]
; CHECK:       %step = select i1 %c, double 1.000000e+00, double 0.000000e+00
; CHECK:       %next = fsub double %fp, %step
; CHECK-NOT:   sitofp
; CHECK:       call void @sink_f64(double %next)
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ -0.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i64 @llvm.fptosi.sat.i64.f64(double %fp)
  call void @sink_i64(i64 %sat)
  %step = select i1 %c, double 1.000000e+00, double 0.000000e+00
  %next = fsub double %fp, %step
  call void @sink_f64(double %next)
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 4
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

; Positive control: the same loop starting at +0.0 never produces -0.0
; (+0.0 - 0.0 == +0.0), so it is still rewritten to an i64 induction.
define void @poszero_start_fsub_zero() {
; CHECK-LABEL: define void @poszero_start_fsub_zero()
; CHECK:       [[IV:%[0-9]+]] = phi i64 [ 0, %entry ], [ [[NEXT:%[0-9]+]], %loop ]
; CHECK-NOT:   call i64 @llvm.fptosi.sat.i64.f64
; CHECK:       call void @sink_i64(i64 [[IV]])
; CHECK:       [[NEXT]] = sub i64 [[IV]], 0
; CHECK:       [[FP:%.*]] = sitofp i64 [[NEXT]] to double
; CHECK:       call void @sink_f64(double [[FP]])
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ 0.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i64 @llvm.fptosi.sat.i64.f64(double %fp)
  call void @sink_i64(i64 %sat)
  %next = fsub double %fp, 0.000000e+00
  call void @sink_f64(double %next)
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 4
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

; Positive control: a nonzero integral start with a nonzero step is rewritten.
define void @one_start_fadd_one() {
; CHECK-LABEL: define void @one_start_fadd_one()
; CHECK:       [[IV:%[0-9]+]] = phi i64 [ 1, %entry ], [ [[NEXT:%[0-9]+]], %loop ]
; CHECK:       [[NEXT]] = add i64 [[IV]], 1
; CHECK:       sitofp i64 [[NEXT]] to double
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ 1.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i64 @llvm.fptosi.sat.i64.f64(double %fp)
  call void @sink_i64(i64 %sat)
  %next = fadd double %fp, 1.000000e+00
  call void @sink_f64(double %next)
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 4
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

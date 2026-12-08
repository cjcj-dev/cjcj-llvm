; RUN: opt -passes='cj-loop-float-opt,verify' -S < %s | FileCheck %s

; Regression tests for CJLoopFloatOpt saturating float-to-int handling:
; 1. Non-i64 fpto{s,u}i.sat (e.g. i32) must not be RAUWed with an i64 PHI.
; 2. Unsigned fptoui.sat.i64 must not be rewritten when the induction range
;    can become negative (negative start or countdown crossing zero).
; 3. Unsigned fptoui.sat.i64 with a provably non-negative range is still
;    rewritten to an i64 PHI.
; 4. Shared select step operand used outside the latch fadd must not be erased.

declare i32 @llvm.fptosi.sat.i32.f64(double)
declare i64 @llvm.fptosi.sat.i64.f64(double)
declare i64 @llvm.fptoui.sat.i64.f64(double)
declare void @sink_i32(i32)
declare void @sink_i64(i64)
declare void @sink_f64(double)

define void @fptosi_sat_i32_not_rewritten() {
; CHECK-LABEL: define void @fptosi_sat_i32_not_rewritten()
; CHECK:       %fp = phi double [ 1.000000e+00, %entry ], [ %next, %loop ]
; CHECK:       %sat = call i32 @llvm.fptosi.sat.i32.f64(double %fp)
; CHECK:       call void @sink_i32(i32 %sat)
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ 1.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i32 @llvm.fptosi.sat.i32.f64(double %fp)
  call void @sink_i32(i32 %sat)
  %next = fadd double %fp, 1.000000e+00
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 4
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

define void @fptoui_sat_i64_negative_start_not_rewritten() {
; CHECK-LABEL: define void @fptoui_sat_i64_negative_start_not_rewritten()
; CHECK:       %fp = phi double [ -1.000000e+00, %entry ], [ %next, %loop ]
; CHECK:       %sat = call i64 @llvm.fptoui.sat.i64.f64(double %fp)
; CHECK:       call void @sink_i64(i64 %sat)
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ -1.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i64 @llvm.fptoui.sat.i64.f64(double %fp)
  call void @sink_i64(i64 %sat)
  %next = fadd double %fp, 1.000000e+00
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 4
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

define void @fptoui_sat_i64_countdown_below_zero_not_rewritten() {
; CHECK-LABEL: define void @fptoui_sat_i64_countdown_below_zero_not_rewritten()
; CHECK:       %fp = phi double [ 1.000000e+00, %entry ], [ %next, %loop ]
; CHECK:       %sat = call i64 @llvm.fptoui.sat.i64.f64(double %fp)
; CHECK:       call void @sink_i64(i64 %sat)
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ 1.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i64 @llvm.fptoui.sat.i64.f64(double %fp)
  call void @sink_i64(i64 %sat)
  %next = fsub double %fp, 1.000000e+00
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 4
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

define void @fptoui_sat_i64_nonnegative_still_rewritten() {
; CHECK-LABEL: define void @fptoui_sat_i64_nonnegative_still_rewritten()
; CHECK:       %[[IV:.*]] = phi i64 [ 1, %entry ], [ %[[NEXT:.*]], %loop ]
; CHECK-NOT:   @llvm.fptoui.sat.i64.f64
; CHECK:       call void @sink_i64(i64 %[[IV]])
; CHECK:       %[[NEXT]] = add i64 %[[IV]], 2
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ 1.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i64 @llvm.fptoui.sat.i64.f64(double %fp)
  call void @sink_i64(i64 %sat)
  %next = fadd double %fp, 2.000000e+00
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 5
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

define void @fptosi_sat_i64_shared_select_preserved(i1 %flag) {
; CHECK-LABEL: define void @fptosi_sat_i64_shared_select_preserved(
; CHECK:       %[[IV:.*]] = phi i64 [ 1, %entry ], [ %[[NEXT:.*]], %loop ]
; CHECK-NOT:   @llvm.fptosi.sat.i64.f64
; CHECK:       call void @sink_i64(i64 %[[IV]])
; CHECK:       %step = select i1 %flag, double 1.000000e+00, double 2.000000e+00
; CHECK:       call void @sink_f64(double %step)
; CHECK:       %[[NEXT]] = add i64 %[[IV]],
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %fp = phi double [ 1.000000e+00, %entry ], [ %next, %loop ]
  %sat = call i64 @llvm.fptosi.sat.i64.f64(double %fp)
  call void @sink_i64(i64 %sat)
  %step = select i1 %flag, double 1.000000e+00, double 2.000000e+00
  call void @sink_f64(double %step)
  %next = fadd double %fp, %step
  %i.next = add nuw nsw i64 %i, 1
  %cond = icmp eq i64 %i.next, 5
  br i1 %cond, label %exit, label %loop

exit:
  ret void
}

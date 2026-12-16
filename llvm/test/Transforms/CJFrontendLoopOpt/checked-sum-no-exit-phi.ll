; RUN: opt --opaque-pointers -mtriple=x86_64-unknown-linux-gnu -passes=cj-frontend-loop-opt -S %s | FileCheck %s

declare { i64, i1 } @llvm.sadd.with.overflow.i64(i64, i64)
declare void @throw_overflow()

; When IndVarSimplify has already rewritten the exit value to a closed-form
; expression and eliminated the exit block's PHI node, CJFrontendLoopOpt must
; still recover the checked-add accumulator from the loop header PHI and emit
; the checked.sum.fast fast path.
; CHECK-LABEL: define i64 @checked_sum_closed_form_exit(
; CHECK: checked.sum.loop:
; CHECK: call { i64, i1 } @llvm.sadd.with.overflow.i64
; CHECK: checked.sum.fast:
; CHECK: br label %exit
define i64 @checked_sum_closed_form_exit(i64 %initial, i64 %first, i64 %second) {
entry:
  %step = add i64 %second, %first
  %scaled = shl i64 %step, 6
  %closed = add i64 %initial, %scaled
  br label %loop

loop:
  %iv = phi i64 [ 0, %entry ], [ %iv.next, %normal2 ]
  %acc = phi i64 [ %initial, %entry ], [ %sum2, %normal2 ]
  %ov1 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %acc, i64 %first)
  %flag1 = extractvalue { i64, i1 } %ov1, 1
  br i1 %flag1, label %overflow1, label %normal1

normal1:
  %sum1 = extractvalue { i64, i1 } %ov1, 0
  %ov2 = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %sum1, i64 %second)
  %flag2 = extractvalue { i64, i1 } %ov2, 1
  br i1 %flag2, label %overflow2, label %normal2

normal2:
  %sum2 = extractvalue { i64, i1 } %ov2, 0
  %iv.next = add nuw nsw i64 %iv, 1
  %cond = icmp ne i64 %iv.next, 64
  br i1 %cond, label %loop, label %exit

overflow1:
  call void @throw_overflow()
  unreachable

overflow2:
  call void @throw_overflow()
  unreachable

exit:
  ret i64 %closed
}

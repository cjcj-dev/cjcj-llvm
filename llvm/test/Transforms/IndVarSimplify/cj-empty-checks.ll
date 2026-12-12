; RUN: opt --cangjie-pipeline -passes='loop-mssa(indvars),verify<loops>,verify<domtree>' -verify-each -S %s | FileCheck %s
; RUN: sed '/^second:/a\  store volatile i32 %i, ptr %dst' %s | opt --cangjie-pipeline -passes=indvars -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/icmp ugt/icmp sgt/g' %s | opt --cangjie-pipeline -passes=indvars -S | FileCheck %s --check-prefix=KEEP

; If both bounds fail at the same index, the first check wins.
; CHECK-LABEL: @check(
; CHECK-DAG: [[A:%.*]] = freeze i64 %a
; CHECK-DAG: [[B:%.*]] = freeze i64 %b
; CHECK: [[MIN:%.*]] = call i64 @llvm.umin.i64
; CHECK: [[TRUNC:%.*]] = trunc i64 [[MIN]] to i32
; CHECK: [[START:%.*]] = call i32 @llvm.umax.i32(i32 [[TRUNC]], i32 3)
; CHECK: %i = phi i32 [ [[START]], %entry ]
; CHECK: icmp ugt i64 [[A]], %index
; CHECK: icmp ugt i64 [[B]], %index
; CHECK: br i1 true, label %done, label %first
; KEEP-LABEL: @check(
; KEEP-NOT: @llvm.umin
; KEEP: phi i{{32|64}} [ 3, %entry ]
define i64 @check(i64 %a, i64 %b, ptr %dst) gc "cangjie" {
entry:
  br label %first
first:
  %i = phi i32 [ 3, %entry ], [ %next, %latch ]
  %index = sext i32 %i to i64
  %ok = icmp ugt i64 %a, %index
  br i1 %ok, label %second, label %badA
second:
  %ok2 = icmp ugt i64 %b, %index
  br i1 %ok2, label %latch, label %badB
latch:
  %next = add nuw i32 %i, 1
  %end = icmp eq i32 %next, 64
  br i1 %end, label %done, label %first
badA:
  ret i64 %index
badB:
  %neg = sub i64 0, %index
  ret i64 %neg
done:
  ret i64 0
}

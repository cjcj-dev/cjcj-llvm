; RUN: opt --cangjie-pipeline -mtriple=x86_64 -mcpu=generic -passes=loop-unroll -S %s | FileCheck %s
; RUN: sed 's/^  ; MEMORY/  %extra = load volatile i64, ptr %%p/' %s | opt --cangjie-pipeline -mtriple=x86_64 -mcpu=generic -passes=loop-unroll -S | FileCheck %s --check-prefix=ROLLED
; RUN: sed 's/ptr %%p) {/ptr %%p) optsize {/' %s | opt --cangjie-pipeline -mtriple=x86_64 -mcpu=generic -passes=loop-unroll -S | FileCheck %s --check-prefix=ROLLED
; RUN: opt --cangjie-pipeline -mtriple=x86_64 -mcpu=generic -unroll-partial-threshold=8 -passes=loop-unroll -S %s | FileCheck %s --check-prefix=ROLLED
; REQUIRES: x86-registered-target

declare { i64, i1 } @llvm.sadd.with.overflow.i64(i64, i64)

; Adjacent iterations can share the high bits of the induction variable.
; CHECK-LABEL: define i64 @extract(
; CHECK: call { i64, i1 } @llvm.sadd.with.overflow.i64
; CHECK: call { i64, i1 } @llvm.sadd.with.overflow.i64
; CHECK: ret i64
; ROLLED-LABEL: define i64 @extract(
; ROLLED: call { i64, i1 } @llvm.sadd.with.overflow.i64
; ROLLED-NOT: call { i64, i1 } @llvm.sadd.with.overflow.i64
; ROLLED: ret i64
define i64 @extract(ptr %p) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %sum = phi i64 [ 0, %entry ], [ %r, %latch ]
  %b0 = and i64 %i, 1
  %s1 = lshr i64 %i, 1
  %b1 = and i64 %s1, 1
  %v1 = add i64 %b0, %b1
  %s2 = lshr i64 %i, 2
  %b2 = and i64 %s2, 1
  %v2 = add i64 %v1, %b2
  %s3 = lshr i64 %i, 3
  %b3 = and i64 %s3, 1
  %v3 = add i64 %v2, %b3
  %s4 = lshr i64 %i, 4
  %b4 = and i64 %s4, 1
  %v4 = add i64 %v3, %b4
  %s5 = lshr i64 %i, 5
  %b5 = and i64 %s5, 1
  %v5 = add i64 %v4, %b5
  %s6 = lshr i64 %i, 6
  %b6 = and i64 %s6, 1
  %v6 = add i64 %v5, %b6
  %s7 = lshr i64 %i, 7
  %b7 = and i64 %s7, 1
  %v7 = add i64 %v6, %b7
  ; MEMORY
  %pair = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %sum, i64 %v7)
  %r = extractvalue { i64, i1 } %pair, 0
  %overflow = extractvalue { i64, i1 } %pair, 1
  br i1 %overflow, label %exit, label %latch

latch:
  %next = add nuw nsw i64 %i, 1
  %done = icmp eq i64 %next, 256
  br i1 %done, label %exit, label %loop

exit:
  ret i64 %r
}

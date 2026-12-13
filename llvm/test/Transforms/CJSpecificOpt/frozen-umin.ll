; RUN: opt --cangjie-pipeline -passes='cj-specific-opt,place-safepoints,verify' -spp-counted-loop-trip-width=16 -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes='cj-specific-opt,place-safepoints,verify' -spp-counted-loop-trip-width=6 -S %s | FileCheck %s --check-prefix=SMALL

target triple = "x86_64-unknown-linux-gnu"
declare i64 @llvm.umin.i64(i64, i64)

define void @bounded(i64 %length, i64 %other, ptr %p) gc "cangjie" {
; CHECK-LABEL: define void @bounded(
; CHECK: %[[F:.*]] = freeze i64 %length
; CHECK: call i64 @llvm.umin.i64(i64 %[[F]], i64 1023)
; CHECK: loop:
; CHECK-NOT: @CJ_MCC_HandleSafepoint
; CHECK: ret void
; SMALL-LABEL: define void @bounded(
; SMALL: loop:
; SMALL: @CJ_MCC_HandleSafepoint
entry:
  %limit = call i64 @llvm.umin.i64(i64 %length, i64 1023)
  %safe = freeze i64 %limit
  %stop = call i64 @llvm.umin.i64(i64 %safe, i64 %other)
  %n = and i64 %stop, -4
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %ptr = getelementptr i64, ptr %p, i64 %i
  store i64 %i, ptr %ptr
  %next = add nuw i64 %i, 4
  %more = icmp ult i64 %next, %n
  br i1 %more, label %loop, label %exit
exit:
  ret void
}

define i64 @variable(i64 %x, i64 %y) gc "cangjie" {
; CHECK-LABEL: define i64 @variable(
; CHECK: %limit = call i64 @llvm.umin.i64(i64 %x, i64 %y)
; CHECK: freeze i64 %limit
  %limit = call i64 @llvm.umin.i64(i64 %x, i64 %y)
  %safe = freeze i64 %limit
  ret i64 %safe
}

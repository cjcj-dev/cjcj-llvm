; RUN: opt --cangjie-pipeline -passes='instcombine,instcombine' -verify-each -S %s | FileCheck %s
; RUN: sed 's/icmp sge/icmp uge/' %s | opt --cangjie-pipeline -passes=instcombine -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/icmp sge/icmp sgt/' %s | opt --cangjie-pipeline -passes=instcombine -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/or i1/and i1/' %s | opt --cangjie-pipeline -passes=instcombine -S | FileCheck %s --check-prefix=KEEP

declare { i64, i1 } @llvm.sadd.with.overflow.i64(i64, i64)

; CHECK-LABEL: @guarded(
; CHECK: [[STABLE:%.*]] = freeze i64 %index
; CHECK: icmp sge i64 [[STABLE]], %n
; CHECK: add nsw i64 [[STABLE]], 1
; CHECK-NOT: call { i64, i1 }
; CHECK: ret { i64, i1 }
; KEEP-LABEL: @guarded(
; KEEP: call { i64, i1 } @llvm.sadd.with.overflow.i64
define { i64, i1 } @guarded(i64 %index, i64 %n, i1 %skip) gc "cangjie" {
entry:
  %past = icmp sge i64 %index, %n
  %bad = or i1 %past, %skip
  br i1 %bad, label %slow, label %body
body:
  %inc = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %index, i64 1)
  ret { i64, i1 } %inc
slow:
  ret { i64, i1 } zeroinitializer
}

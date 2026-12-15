; RUN: opt -passes=cj-simple-opt -S < %s | FileCheck %s
; RUN: llvm-as %s -o - | opt -discard-value-names -passes=cj-simple-opt -S | FileCheck %s --check-prefix=NONAMES
target triple = "aarch64--linux-gnu"

define void @"foo"(double* %X) gc "cangjie" {
bb1:
  ; CHECK:        %1 = fptosi double %0 to i64
  ; CHECK-NEXT:   %2 = call i64 @llvm.cj.get.fp.state.i64(i64 %1)
  ; CHECK-NEXT:   %3 = and i64 %2, 1
  ; CHECK-NEXT:   %4 = icmp eq i64 %3, 0
  ; CHECK-NEXT:   br i1 %4, label %upper.bound.ok, label %fp.convert.exception, !cj.fp.convert.check !0
  ; NONAMES-LABEL: define void @foo(
  ; NONAMES:      fptosi double %{{[0-9]+}} to i64
  ; NONAMES-NEXT: call i64 @llvm.cj.get.fp.state.i64(
  ; NONAMES-NEXT: and i64
  ; NONAMES-NEXT: icmp eq i64
  ; NONAMES-NEXT: br i1 {{.*}}, !cj.fp.convert.check !0

  %0 = load double, double* %X, align 8
  %1 = bitcast double %0 to i64
  %2 = and i64 %1, 9218868437227405312
  %notInfOrNan = icmp ne i64 %2, 9218868437227405312
  br i1 %notInfOrNan, label %not.inf.nan, label %inf.or.nan, !cj.fp.convert.check !1

not.inf.nan:
  %f2i.lt.min = fcmp olt double 0xC3E0000000000001, %0
  br i1 %f2i.lt.min, label %lower.bound.ok, label %lower.bound.overflow, !cj.fp.convert.check !2

lower.bound.ok:
  %f2i.gt.max = fcmp olt double %0, 0x43E0000000000000
  br i1 %f2i.gt.max, label %upper.bound.ok, label %upper.bound.overflow, !cj.fp.convert.check !3

upper.bound.ok:
  %3 = fptosi double %0 to i64
  br label %bb2

inf.or.nan:
  unreachable

lower.bound.overflow:
  unreachable

upper.bound.overflow:
  unreachable

bb2:
  ret void
}

; P1-1 negative test: an intervening side effect between bitcast and br must
; prevent splitting the block at bitcast and moving the store into the cold
; exception path.
; CHECK-LABEL: define void @foo_intervening_store(
; CHECK-NOT: llvm.cj.get.fp.state
; CHECK: store i64 42, i64* %Sink
; CHECK: br i1 %notInfOrNan, label %not.inf.nan, label %inf.or.nan
; NONAMES-LABEL: define void @foo_intervening_store(
; NONAMES-NOT: llvm.cj.get.fp.state
; NONAMES: ret void
define void @foo_intervening_store(double* %X, i64* %Sink) gc "cangjie" {
bb1:
  %0 = load double, double* %X, align 8
  %1 = bitcast double %0 to i64
  store i64 42, i64* %Sink, align 8
  %2 = and i64 %1, 9218868437227405312
  %notInfOrNan = icmp ne i64 %2, 9218868437227405312
  br i1 %notInfOrNan, label %not.inf.nan, label %inf.or.nan, !cj.fp.convert.check !1

not.inf.nan:
  %f2i.lt.min = fcmp olt double 0xC3E0000000000001, %0
  br i1 %f2i.lt.min, label %lower.bound.ok, label %lower.bound.overflow, !cj.fp.convert.check !2

lower.bound.ok:
  %f2i.gt.max = fcmp olt double %0, 0x43E0000000000000
  br i1 %f2i.gt.max, label %upper.bound.ok, label %upper.bound.overflow, !cj.fp.convert.check !3

upper.bound.ok:
  %3 = fptosi double %0 to i64
  br label %bb2

inf.or.nan:
  unreachable

lower.bound.overflow:
  unreachable

upper.bound.overflow:
  unreachable

bb2:
  ret void
}

; CHECK: !0 = !{!"fp.convert.exception"}
; NONAMES: !0 = !{!"fp.convert.exception"}
!1 = !{!"not.inf.nan"}
!2 = !{!"lower.bound.ok"}
!3 = !{!"upper.bound.ok"}

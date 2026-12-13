; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes='loop-vectorize,verify<loops>,verify<domtree>,verify<scalar-evolution>' -verify-each -S %s | FileCheck %s
; RUN: sed 's/sitofp i64 %%i/sitofp i64 %%n/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-vectorize -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^  %%f =/i\  call void @observe(i64 %%i)' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-vectorize -S | FileCheck %s --check-prefix=KEEP

declare void @observe(i64)

; KEEP-NOT: prefix
; CHECK-LABEL: @series(
; CHECK: outer:
; CHECK: [[START:%.*]] = phi i64 [ 1, %entry ], [ {{.*}}, %advance ]
; CHECK: [[SUM:%.*]] = phi double [ 0.000000e+00, %entry ], [ {{.*}}, %advance ]
; CHECK: inner:
; CHECK: %i = phi i64 [ [[START]], %outer ],
; CHECK: %acc = phi double [ [[SUM]], %outer ],
; CHECK: advance:
; CHECK: [[I:%.*]] = phi i64 [ %i, %inner ]
; CHECK: [[ACC:%.*]] = phi double [ %acc, %inner ]
; CHECK: icmp uge i64 %larger, %n
; CHECK: select i1 {{.*}}, i64 [[I]], i64 1
; CHECK: select i1 {{.*}}, double [[ACC]], double 0.000000e+00
define double @series(i64 %limit) gc "cangjie" {
entry:
  br label %outer
outer:
  %n = phi i64 [ 32, %entry ], [ %larger, %advance ]
  %total = phi double [ 0.0, %entry ], [ %add, %advance ]
  br label %inner
inner:
  %i = phi i64 [ 1, %outer ], [ %next, %step ]
  %acc = phi double [ 0.0, %outer ], [ %sum, %step ]
  %f = sitofp i64 %i to double
  %d = fdiv double 1.0, %f
  %sum = fadd double %acc, %d
  %done = icmp eq i64 %i, %n
  br i1 %done, label %advance, label %step
step:
  %next = add i64 %i, 1
  br label %inner
advance:
  %add = fadd double %total, %sum
  %larger = shl i64 %n, 1
  %more = icmp ult i64 %larger, %limit
  br i1 %more, label %outer, label %exit
exit:
  ret double %add
}

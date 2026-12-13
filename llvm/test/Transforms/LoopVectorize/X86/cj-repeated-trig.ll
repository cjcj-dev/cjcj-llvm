; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes='loop-vectorize,loop-vectorize,verify<domtree>,verify<loops>' -verify-each -S %s | FileCheck %s
; RUN: sed 's/gc "cangjie"/strictfp gc "cangjie"/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-vectorize -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/fmul double %%scale/fmul double %%factor/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-vectorize -S | FileCheck %s --check-prefix=KEEP

declare double @llvm.sin.f64(double)
declare void @fail()

; KEEP-NOT: alloca
; KEEP: call double @llvm.sin.f64
; CHECK-LABEL: @rows(
; CHECK: alloca [128 x i64]
; CHECK: alloca [128 x double]
; CHECK-NOT: alloca
; CHECK: call void @llvm.memset
; CHECK: and i64 {{.*}}, 127
; CHECK: freeze i64
; CHECK: icmp eq i64 {{.*}}, 0
; CHECK: icmp ne i64
; CHECK: br i1
; CHECK: call double @llvm.sin.f64
; CHECK: store double
; CHECK: store i64
; CHECK: br label
; CHECK: load double
; CHECK: fmul double
define void @rows(ptr %a, i64 %n, i64 %m, i64 %len, double %scale) gc "cangjie" {
entry:
  br label %row
row:
  %r = phi i64 [ 0, %entry ], [ %inc, %latch ]
  %factor = sitofp i64 %r to double
  %offset = mul i64 %n, %r
  br label %col
col:
  %i = phi i64 [ 0, %row ], [ %next, %body ]
  %idx = add i64 %offset, %i
  %ok = icmp ult i64 %idx, %len
  br i1 %ok, label %body, label %trap
body:
  %f = sitofp i64 %i to double
  %arg = fmul double %scale, %f
  %s = call double @llvm.sin.f64(double %arg)
  %v = fmul double %s, %factor
  %p = getelementptr double, ptr %a, i64 %idx
  store double %v, ptr %p
  %next = add nuw i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %latch, label %col
latch:
  %inc = add i64 %r, 1
  %exit = icmp eq i64 %inc, %m
  br i1 %exit, label %end, label %row
trap:
  call void @fail()
  unreachable
end:
  ret void
}

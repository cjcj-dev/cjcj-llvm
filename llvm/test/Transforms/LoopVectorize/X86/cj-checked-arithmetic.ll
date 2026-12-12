; RUN: opt --cangjie-pipeline -mtriple=x86_64 -passes='loop-vectorize,verify<domtree>,verify<loops>' -verify-each -S %s | FileCheck %s
; RUN: sed 's/%next, %n/%next, %i/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-vectorize -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/i64 3)/i64 9223372036854775807)/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-vectorize -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/gc "cangjie"/optsize gc "cangjie"/' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes=loop-vectorize -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/label %%body$/label %%bounds/; /^body:/i bounds:\n  %%stop = icmp eq i64 %%i, %%offset\n  br i1 %%stop, label %%trap, label %%body' %s | opt --cangjie-pipeline -mtriple=x86_64 -passes='loop-vectorize,loop-vectorize,verify<domtree>,verify<loops>' -verify-each -S | FileCheck %s --check-prefix=BOUNDS

declare { i64, i1 } @llvm.sadd.with.overflow.i64(i64, i64)
declare { i64, i1 } @llvm.smul.with.overflow.i64(i64, i64)
declare void @fail()

; KEEP-LABEL: @reduce(
; KEEP-NOT: arith.fast
; KEEP: call { i64, i1 } @llvm.smul.with.overflow
; BOUNDS-LABEL: @reduce(
; BOUNDS: [[N:%.*]] = freeze i64 %n
; BOUNDS: [[OFFSET:%.*]] = freeze i64 %offset
; BOUNDS: icmp uge i64 [[OFFSET]], [[N]]
; BOUNDS: arith.fast:
; BOUNDS: add nsw i64 {{.*}}, [[OFFSET]]
; BOUNDS-NOT: freeze i64 %n
; BOUNDS: call { i64, i1 } @llvm.smul.with.overflow
; CHECK-LABEL: @reduce(
; CHECK: freeze i64 %n
; CHECK: icmp ugt i64
; CHECK: icmp ult i64
; CHECK: br i1 {{.*}}, label %arith.fast.ph, label %arith.slow.ph
; CHECK: arith.fast:
; CHECK: add nsw i64
; CHECK: mul nsw i64
; CHECK: lshr i64
; CHECK: add nsw i64
; CHECK: fdiv double
; CHECK: fadd double
; CHECK: br i1
; CHECK: call { i64, i1 } @llvm.sadd.with.overflow
; CHECK: call { i64, i1 } @llvm.smul.with.overflow
; CHECK: call void @fail()
define double @reduce(i64 %n, i64 %offset, ptr addrspace(1) %p) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 1, %entry ], [ %next, %body ]
  %sum = phi double [ 0.0, %entry ], [ %acc, %body ]
  %a = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %i, i64 %offset)
  %x = extractvalue { i64, i1 } %a, 0
  %oa = extractvalue { i64, i1 } %a, 1
  br i1 %oa, label %trap, label %square
square:
  %m = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %x, i64 %x)
  %y = extractvalue { i64, i1 } %m, 0
  %om = extractvalue { i64, i1 } %m, 1
  br i1 %om, label %trap, label %shift
shift:
  %half = sdiv i64 %y, 2
  %b = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %half, i64 3)
  %z = extractvalue { i64, i1 } %b, 0
  %ob = extractvalue { i64, i1 } %b, 1
  br i1 %ob, label %trap, label %body
body:
  %d = sitofp i64 %z to double
  %ptr = getelementptr double, ptr addrspace(1) %p, i64 %i
  %v = load double, ptr addrspace(1) %ptr
  %q = fdiv double %v, %d
  %acc = fadd double %sum, %q
  %next = add nuw i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop
trap:
  call void @fail()
  unreachable
exit:
  ret double %acc
}

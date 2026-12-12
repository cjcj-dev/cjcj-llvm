; RUN: opt --cangjie-pipeline -passes='loop-mssa(indvars),verify<loops>,verify<domtree>' -verify-each -S %s | FileCheck %s
; RUN: sed 's/97/1000000007/g' %s | opt --cangjie-pipeline -passes=indvars -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/97/1000003/g' %s | opt --cangjie-pipeline -passes=indvars -S | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/gc "cangjie"/optsize gc "cangjie"/' %s | opt --cangjie-pipeline -passes=indvars -S | FileCheck %s --check-prefix=KEEP

; f(x) = (13*x + 5) mod 97, f^4(x) = (43*x + 66) mod 97.
; The first multiply or add can overflow for an unrestricted seed.
; CHECK-LABEL: @generate(
; CHECK: freeze i32 %seed
; CHECK-COUNT-4: urem i32 {{.*}}, 97
; CHECK: [[X:%.*]] = phi i32
; CHECK: call { i32, i1 } @llvm.umul.with.overflow
; CHECK: br i1 {{.*}}, label %overflow
; CHECK: call { i32, i1 } @llvm.uadd.with.overflow
; CHECK: br i1 {{.*}}, label %overflow
; CHECK: store i32 [[X]],
; CHECK: mul i32 [[X]], 43
; CHECK: add i32 {{.*}}, 66
; CHECK: urem i32 {{.*}}, 97
; KEEP-LABEL: @generate(
; KEEP-NOT: mod.iv
; KEEP: urem i32
define void @generate(i32 %seed, ptr %p, i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %x = phi i32 [ %seed, %entry ], [ %r, %body ]
  %mul = call { i32, i1 } @llvm.umul.with.overflow.i32(i32 %x, i32 13)
  %om = extractvalue { i32, i1 } %mul, 1
  br i1 %om, label %overflow, label %add
add:
  %a = extractvalue { i32, i1 } %mul, 0
  %sum = call { i32, i1 } @llvm.uadd.with.overflow.i32(i32 %a, i32 5)
  %oa = extractvalue { i32, i1 } %sum, 1
  br i1 %oa, label %overflow, label %body
body:
  %b = extractvalue { i32, i1 } %sum, 0
  %r = urem i32 %b, 97
  %slot = getelementptr i32, ptr %p, i64 %i
  store i32 %r, ptr %slot
  %next = add nuw i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop
overflow:
  call void @trap()
  unreachable
exit:
  ret void
}
declare void @trap()
declare { i32, i1 } @llvm.umul.with.overflow.i32(i32, i32)
declare { i32, i1 } @llvm.uadd.with.overflow.i32(i32, i32)

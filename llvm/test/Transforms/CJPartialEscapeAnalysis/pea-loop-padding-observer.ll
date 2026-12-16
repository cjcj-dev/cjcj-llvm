; REQUIRES: native, target=x86_64{{.*}}-linux{{.*}}
; RUN: split-file %s %t
; RUN: opt -opaque-pointers -passes='cgscc(cj-pea),verify' -S %t/loop.ll -o %t/promoted.ll
; RUN: FileCheck %s < %t/promoted.ll
; RUN: llvm-link -opaque-pointers %t/promoted.ll %t/observer.ll -o %t/run.bc
; RUN: lli -opaque-pointers %t/run.bc
; Link the borrower only after PEA, so the pass sees just nocapture.
; CHECK-LABEL: define void @twice(
; CHECK: alloca
; CHECK-NOT: call {{.*}}@CJ_MCC_NewObject
; CHECK: call void @borrow(

;--- loop.ll
target datalayout = "e-p:64:64-p1:64:64-i64:64"
target triple = "x86_64-unknown-linux-gnu"
%TypeInfo = type { i8 }
%Padded = type { i8, i64, i64 }
@padded.ti = global %TypeInfo zeroinitializer, !RelatedType !0
declare ptr addrspace(1) @CJ_MCC_NewObject(ptr, i32)
declare void @borrow(ptr addrspace(1) nocapture)

define void @twice() gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %o = call ptr addrspace(1) @CJ_MCC_NewObject(ptr @padded.ti, i32 32)
  %a = getelementptr i8, ptr addrspace(1) %o, i64 8
  %b = getelementptr i8, ptr addrspace(1) %o, i64 16
  %c = getelementptr i8, ptr addrspace(1) %o, i64 24
  store i8 1, ptr addrspace(1) %a
  store i64 2, ptr addrspace(1) %b
  store i64 3, ptr addrspace(1) %c
  call void @borrow(ptr addrspace(1) %o)
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 2
  br i1 %done, label %exit, label %loop
exit:
  ret void
}
!0 = !{%Padded undef}

;--- observer.ll
target datalayout = "e-p:64:64-p1:64:64-i64:64"
target triple = "x86_64-unknown-linux-gnu"
@seen = global [2 x i8] [i8 -1, i8 -1]
@calls = global i32 0
declare void @twice()
define void @borrow(ptr addrspace(1) nocapture %obj) {
  %p = getelementptr i8, ptr addrspace(1) %obj, i64 9
  %old = load i8, ptr addrspace(1) %p
  %index = load i32, ptr @calls
  %slot = getelementptr [2 x i8], ptr @seen, i32 0, i32 %index
  store i8 %old, ptr %slot
  store i8 1, ptr addrspace(1) %p
  %next = add i32 %index, 1
  store i32 %next, ptr @calls
  ret void
}
define i32 @main() {
  call void @twice()
  %values = load i16, ptr @seen, align 1
  %bad = icmp ne i16 %values, 0
  %rc = zext i1 %bad to i32
  ret i32 %rc
}

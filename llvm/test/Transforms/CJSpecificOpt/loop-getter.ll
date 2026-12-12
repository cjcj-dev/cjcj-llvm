; RUN: opt --cangjie-pipeline -passes='default<O2>' -S %s | FileCheck %s
; RUN: sed 's/; SECOND //' %s | opt --cangjie-pipeline -passes='default<O2>' -S | FileCheck %s --check-prefix=KEEP

target triple = "x86_64-unknown-linux-gnu"

@method = global ptr @key
define internal i64 @key(ptr addrspace(1) %env, ptr addrspace(1) %obj, ptr %ti) gc "cangjie" {
  %p = getelementptr i64, ptr addrspace(1) %obj, i64 2
  %v = load i64, ptr addrspace(1) %p
  ret i64 %v
}

; SECOND @method2 = global ptr @other
; SECOND define internal i64 @other(ptr addrspace(1) %env, ptr addrspace(1) %obj, ptr %ti) gc "cangjie" {
; SECOND   %p = getelementptr i64, ptr addrspace(1) %obj, i64 3
; SECOND   %v = load i64, ptr addrspace(1) %p
; SECOND   ret i64 %v
; SECOND }

; A different closure must still be called and have its live roots relocated.
; CHECK-LABEL: define i64 @sum(
; CHECK: icmp eq ptr {{.*}}@key
; CHECK: br i1
; CHECK: load i64, ptr addrspace(1)
; CHECK: @llvm.cj.gc.statepoint({{.*}}elementtype(i64 {{.*}}) %
; CHECK: @llvm.cj.gc.relocate
; CHECK: phi i64
; KEEP-LABEL: define i64 @sum(
; KEEP-NOT: @key
; KEEP: @llvm.cj.gc.statepoint({{.*}}elementtype(i64 {{.*}}) %
define i64 @sum(ptr addrspace(1) %closure, ptr addrspace(1) %obj, i64 %n) gc "cangjie" {
entry:
  %field = getelementptr ptr, ptr addrspace(1) %closure, i64 2
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %sum = phi i64 [ 0, %entry ], [ %total, %loop ]
  %fn = load ptr, ptr addrspace(1) %field
  %v = call i64 %fn(ptr addrspace(1) %closure, ptr addrspace(1) %obj, ptr null)
  %total = add i64 %sum, %v
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i64 %total
}

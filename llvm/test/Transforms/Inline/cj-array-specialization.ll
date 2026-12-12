; RUN: opt --cangjie-pipeline -passes=inline -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes=inline -inline-threshold=225 -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/%n) gc/%n) cold gc/' %s | opt --cangjie-pipeline -passes=inline -S | FileCheck %s --check-prefix=KEEP
;
; Keep a reference to simulate a method that can be invoked by reflection.
; Direct calls can specialize the bound without changing the generic body.
%ArrayLayout.i64 = type { i64, [0 x i64] }
@methods = global ptr @kernel

declare void @consume(i64)

define internal void @kernel(ptr addrspace(1) %data, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %next = add nuw i64 %i, 1
  %a = getelementptr inbounds %ArrayLayout.i64, ptr addrspace(1) %data, i64 0, i32 1, i64 %i
  %b = getelementptr inbounds %ArrayLayout.i64, ptr addrspace(1) %data, i64 0, i32 1, i64 %next
  %x = load i64, ptr addrspace(1) %a
  %y = load i64, ptr addrspace(1) %b
  call void @consume(i64 %x)
  call void @consume(i64 %y)
  call void @consume(i64 %x)
  call void @consume(i64 %y)
  call void @consume(i64 %x)
  call void @consume(i64 %y)
  call void @consume(i64 %x)
  call void @consume(i64 %y)
  %more = icmp ult i64 %next, %n
  br i1 %more, label %loop, label %exit

exit:
  ret void
}

; CHECK-LABEL: @caller(
; CHECK-NOT: call void @kernel
; CHECK: call void @consume
; CHECK: ret void
; KEEP-LABEL: @caller(
; KEEP: call void @kernel
define void @caller(ptr addrspace(1) %p) gc "cangjie" {
  call void @kernel(ptr addrspace(1) %p, i64 32)
  ret void
}

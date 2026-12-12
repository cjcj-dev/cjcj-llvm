; RUN: opt --cangjie-pipeline -passes=inline -verify-each -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes=inline -inline-threshold=225 -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/i64 16)/i64 4096)/' %s | opt --cangjie-pipeline -passes=inline -S | FileCheck %s --check-prefix=KEEP

%ArrayLayout.Int64 = type { i64, [0 x i64] }
declare ptr addrspace(1) @CJ_MCC_NewArray64(ptr, i64, i64)
declare void @consume(i64)

define void @scratch(i64 %n) gc "cangjie" {
entry:
  %length = freeze i64 %n
  %a = call ptr addrspace(1) @CJ_MCC_NewArray64(ptr null, i64 %length, i64 poison)
  %b = call ptr addrspace(1) @CJ_MCC_NewArray64(ptr null, i64 %length, i64 poison)
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %x = getelementptr inbounds %ArrayLayout.Int64, ptr addrspace(1) %a, i64 0, i32 1, i64 %i
  %y = getelementptr inbounds %ArrayLayout.Int64, ptr addrspace(1) %b, i64 0, i32 1, i64 %i
  %v = load i64, ptr addrspace(1) %x
  store i64 %v, ptr addrspace(1) %y
  call void @consume(i64 %v)
  call void @consume(i64 %i)
  call void @consume(i64 %v)
  call void @consume(i64 %i)
  call void @consume(i64 %v)
  call void @consume(i64 %i)
  %next = add nuw i64 %i, 1
  %more = icmp ult i64 %next, %n
  br i1 %more, label %loop, label %exit
exit:
  ret void
}

; CHECK-LABEL: @caller(
; CHECK-NOT: call void @scratch
; CHECK: call ptr addrspace(1) @CJ_MCC_NewArray64
; KEEP-LABEL: @caller(
; KEEP: call void @scratch
define void @caller() gc "cangjie" {
  call void @scratch(i64 16)
  ret void
}

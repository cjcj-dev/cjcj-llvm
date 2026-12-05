; RUN: echo "field body" > %t
; RUN: opt -opaque-pointers --cangjie-pipeline -enable-new-pm=0 -extract-blocks -extract-blocks-file=%t -S %s | FileCheck %s

declare void @consume(ptr addrspace(1))

define void @field() {
entry:
  %array = alloca [4 x i32], align 4
  %field = getelementptr inbounds [4 x i32], ptr %array, i64 0, i64 3
  %managed = addrspacecast ptr %field to ptr addrspace(1)
  br label %body
body:
  call void @consume(ptr addrspace(1) %managed)
  br label %exit
exit:
  ret void
}

; CHECK-LABEL: define void @field(
; CHECK: call void @field.body(ptr %array)
; CHECK-LABEL: define internal void @field.body(ptr %array)
; CHECK: [[FIELD:%.*]] = getelementptr inbounds i8, ptr %array, i64 12
; CHECK-NEXT: [[MANAGED:%.*]] = addrspacecast ptr [[FIELD]] to ptr addrspace(1)
; CHECK: call void @consume(ptr addrspace(1) [[MANAGED]])

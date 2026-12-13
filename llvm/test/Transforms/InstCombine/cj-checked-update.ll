; RUN: opt --cangjie-pipeline -passes=instcombine -S %s | FileCheck %s
; RUN: opt -passes=instcombine -S %s | FileCheck %s --check-prefix=KEEP
; RUN: sed 's/ptr addrspace(1) %%again, i64 %%i/ptr addrspace(1) %%again, i64 %%n/' %s | opt --cangjie-pipeline -passes=instcombine -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^define available_externally/s/ gc / inlinehint gc /' %s | opt --cangjie-pipeline -passes=instcombine -S | FileCheck %s --check-prefix=KEEP
; RUN: sed '/^define available_externally/s/ gc / "function-inline-threshold"="400" gc /' %s | opt --cangjie-pipeline -passes=instcombine -S | FileCheck %s --check-prefix=HIGH
; RUN: sed '/^  call void @set/s/$/ "function-inline-threshold"="400"/' %s | opt --cangjie-pipeline -passes=instcombine -S | FileCheck %s --check-prefix=HIGH
; RUN: sed '/^  call void @set/s/$/ "function-inline-threshold"="250"/' %s | opt --cangjie-pipeline -passes=instcombine -S | FileCheck %s

define available_externally void @set(ptr addrspace(1) %obj, i64 %i, i64 %x) gc "cangjie" {
  %slot = getelementptr i64, ptr addrspace(1) %obj, i64 %i
  store i64 %x, ptr addrspace(1) %slot
  ret void
}

; CHECK-LABEL: @update(
; CHECK: call void @set({{.*}}) #[[ATTR:[0-9]+]]
; CHECK: attributes #[[ATTR]] = { {{.*}}"function-inline-threshold"="275"
; KEEP-NOT: function-inline-threshold
; HIGH-NOT: "function-inline-threshold"="275"
; HIGH: "function-inline-threshold"="400"
; HIGH-NOT: "function-inline-threshold"="275"
define void @update(ptr addrspace(1) %field, i64 %n) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %obj = load ptr addrspace(1), ptr addrspace(1) %field
  %len = load i64, ptr addrspace(1) %obj
  %ok = icmp ult i64 %i, %len
  br i1 %ok, label %body, label %fail
body:
  %again = load ptr addrspace(1), ptr addrspace(1) %field
  call void @set(ptr addrspace(1) %again, i64 %i, i64 %len)
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, %n
  br i1 %done, label %exit, label %loop
fail:
  call void @throw()
  unreachable
exit:
  ret void
}

declare void @throw()

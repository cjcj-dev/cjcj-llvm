; RUN: opt --cangjie-pipeline -passes='loop-unroll,verify<loops>,verify<domtree>' -S %s | FileCheck %s
; RUN: sed 's/, !GC_Read_Ref_IID !0//' %s | opt --cangjie-pipeline -passes=loop-unroll -S | FileCheck %s --check-prefix=KEEP
; RUN: opt --cangjie-pipeline -unroll-allow-peeling=false -passes=loop-unroll -S %s | FileCheck %s --check-prefix=KEEP

; CHECK-LABEL: @copy(
; CHECK: body.peel:
; CHECK: load ptr addrspace(1)
; CHECK: store i64
; CHECK: body:
; KEEP-NOT: body.peel
define void @copy(ptr addrspace(1) %src, ptr addrspace(1) %dst, i64 %n, i64 %limit) gc "cangjie" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %ok = icmp ult i64 %i, %limit
  br i1 %ok, label %body, label %fail
body:
  %a = load ptr addrspace(1), ptr addrspace(1) %src, !GC_Read_Ref_IID !0
  %b = load ptr addrspace(1), ptr addrspace(1) %dst, !GC_Read_Ref_IID !0
  %p = getelementptr i64, ptr addrspace(1) %a, i64 %i
  %q = getelementptr i64, ptr addrspace(1) %b, i64 %i
  %v = load i64, ptr addrspace(1) %p
  store i64 %v, ptr addrspace(1) %q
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
!0 = !{}

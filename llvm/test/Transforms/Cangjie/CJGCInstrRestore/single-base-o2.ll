; RUN: opt -cangjie-pipeline -passes='default<O2>' -print-after=cj-gcinstr-replace -disable-output %s 2>&1 | FileCheck %s

target triple = "x86_64-unknown-linux-gnu"
target datalayout = "e-p:64:64-p1:64:64"

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare ptr addrspace(1) @array_base()

define ptr addrspace(1) @select_field(ptr addrspace(1) %heap, i1 %first) gc "cangjie" {
; CHECK-LABEL: IR Dump After CJGCInstrReplace on select_field
; CHECK:       load ptr addrspace(1), ptr addrspace(1) %slot{{.*}}!GC_Read_Ref_IID
  %a = getelementptr i8, ptr addrspace(1) %heap, i64 8
  %b = getelementptr i8, ptr addrspace(1) %heap, i64 16
  %slot = select i1 %first, ptr addrspace(1) %a, ptr addrspace(1) %b
  %ref = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %heap, ptr addrspace(1) %slot)
  ret ptr addrspace(1) %ref
}

define void @fill_array(ptr addrspace(1) %value, i64 %count) gc "cangjie" {
; CHECK-LABEL: IR Dump After CJGCInstrReplace on fill_array
; CHECK:       %slot = phi ptr addrspace(1) [ %first, %entry ], [ %next, %loop ]
; CHECK-NEXT:  store ptr addrspace(1) %value, ptr addrspace(1) %slot{{.*}}!GC_Write_Ref_IID
entry:
  %array = call ptr addrspace(1) @array_base()
  %first = getelementptr i8, ptr addrspace(1) %array, i64 16
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop ]
  %slot = phi ptr addrspace(1) [ %first, %entry ], [ %next, %loop ]
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %value, ptr addrspace(1) %array, ptr addrspace(1) %slot)
  %next = getelementptr ptr addrspace(1), ptr addrspace(1) %slot, i64 1
  %i.next = add i64 %i, 1
  %done = icmp eq i64 %i.next, %count
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

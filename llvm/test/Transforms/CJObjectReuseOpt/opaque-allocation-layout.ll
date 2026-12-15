; RUN: opt --opaque-pointers -passes=cj-object-reuse-opt --cangjie-pipeline -verify-each -S %s | FileCheck %s

%TypeInfo = type { ptr, i8, i8, i16, i32 }
%Padded = type { i8, i32 }
@ti = global %TypeInfo { ptr null, i8 22, i8 65, i16 2, i32 8 }, !RelatedType !0 #0
declare void @"class<init>"(ptr addrspace(1) nocapture, ptr)
attributes #0 = { "NotModifiableClass" }

; CHECK-LABEL: define void @same(
; CHECK-COUNT-2: call void @"class<init>"(ptr addrspace(1) %a, ptr @ti)
define void @same() {
  %first = alloca %Padded
  %a = addrspacecast ptr %first to ptr addrspace(1)
  call void @"class<init>"(ptr addrspace(1) %a, ptr @ti)
  %second = alloca %Padded
  %b = addrspacecast ptr %second to ptr addrspace(1)
  call void @"class<init>"(ptr addrspace(1) %b, ptr @ti)
  ret void
}
; CHECK-LABEL: define void @different(
; CHECK: call void @"class<init>"(ptr addrspace(1) %a, ptr @ti)
; CHECK: call void @"class<init>"(ptr addrspace(1) %b, ptr @ti)
define void @different() {
  %first = alloca %Padded
  %a = addrspacecast ptr %first to ptr addrspace(1)
  call void @"class<init>"(ptr addrspace(1) %a, ptr @ti)
  %second = alloca i64
  %b = addrspacecast ptr %second to ptr addrspace(1)
  call void @"class<init>"(ptr addrspace(1) %b, ptr @ti)
  ret void
}

declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)

; The allocation TypeInfo identifies the heap layout without a pointer cast.
; CHECK-LABEL: define void @heap(
; CHECK-COUNT-2: call void @"class<init>"(ptr addrspace(1) %a, ptr @ti)
define void @heap() {
  %a = call noalias ptr addrspace(1) @llvm.cj.malloc.object(ptr @ti, i32 8)
  call void @"class<init>"(ptr addrspace(1) %a, ptr @ti)
  %b = call noalias ptr addrspace(1) @llvm.cj.malloc.object(ptr @ti, i32 8)
  call void @"class<init>"(ptr addrspace(1) %b, ptr @ti)
  ret void
}
!0 = !{%Padded undef}

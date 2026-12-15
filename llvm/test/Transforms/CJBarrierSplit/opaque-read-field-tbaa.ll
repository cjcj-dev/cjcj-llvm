; RUN: opt -passes=cj-barrier-split -verify-each -S %s | FileCheck %s

%Pair = type { ptr addrspace(1), i64 }
%Outer = type { i64, %Pair }
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
declare void @may_change_slot(ptr addrspace(1))
declare void @consume(ptr)

; Both barrier reads survive a possible change to the slot.
; CHECK-LABEL: define void @whole(
; CHECK: load ptr addrspace(1), ptr addrspace(1) {{.*}}, !tbaa ![[TAG:[0-9]+]]
; CHECK: call void @may_change_slot
; CHECK: load ptr addrspace(1), ptr addrspace(1) {{.*}}, !tbaa ![[TAG]]
define void @whole(ptr addrspace(1) %owner, ptr addrspace(1) %src) gc "cangjie" {
  %out = alloca %Pair
  call void @llvm.cj.gcread.struct.i64(ptr %out, ptr addrspace(1) %owner, ptr addrspace(1) %src, i64 16), !tbaa.struct !0
  call void @consume(ptr %out)
  call void @may_change_slot(ptr addrspace(1) %src)
  call void @llvm.cj.gcread.struct.i64(ptr %out, ptr addrspace(1) %owner, ptr addrspace(1) %src, i64 16), !tbaa.struct !0
  call void @consume(ptr %out)
  ret void
}

; CHECK-LABEL: define void @subrecord(
; CHECK: load ptr addrspace(1), ptr addrspace(1) {{.*}}, align 8{{$}}
define void @subrecord(ptr addrspace(1) %owner, ptr addrspace(1) %src) gc "cangjie" {
  %out = alloca %Outer
  %field = getelementptr %Outer, ptr %out, i32 0, i32 1
  call void @llvm.cj.gcread.struct.i64(ptr %field, ptr addrspace(1) %owner, ptr addrspace(1) %src, i64 16), !AggType !5, !tbaa.struct !0
  ret void
}

; CHECK-LABEL: define void @partial_tag(
; CHECK: load ptr addrspace(1), ptr addrspace(1) {{.*}}, align 8{{$}}
define void @partial_tag(ptr addrspace(1) %owner, ptr addrspace(1) %src) gc "cangjie" {
  %out = alloca %Pair
  call void @llvm.cj.gcread.struct.i64(ptr %out, ptr addrspace(1) %owner, ptr addrspace(1) %src, i64 16), !tbaa.struct !4
  ret void
}

!0 = !{i64 0, i64 8, !1}
!1 = !{!2, !2, i64 0}
!2 = !{!"ref", !3}
!3 = !{!"root"}
!4 = !{i64 0, i64 4, !1}
!5 = !{%Pair undef}

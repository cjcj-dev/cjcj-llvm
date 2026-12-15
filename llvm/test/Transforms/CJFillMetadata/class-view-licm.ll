; RUN: opt --cangjie-pipeline -passes='function(insert-cj-tbaa),cj-fill-metadata,function(cj-gcinstr-replace,loop-mssa(licm))' -verify-each -S %s | FileCheck %s
; RUN: sed 's/!"Holder.ti", !"", !3, !3, !4, !5/!"Holder.ti", !"", !3, !3, !3, !4/' %s | opt --cangjie-pipeline -passes='function(insert-cj-tbaa),cj-fill-metadata,function(cj-gcinstr-replace,loop-mssa(licm))' -verify-each -S | FileCheck %s --check-prefix=STATIC

target datalayout = "e-p:64:64-p1:64:64-i64:64"
%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
%View = type { ptr addrspace(1), i64, i64 }
%Holder = type { %View }
%ArrayBase = type { i64 }
%ArrayLayout.Int64 = type { %ArrayBase, [0 x i64] }
@Holder.ti = internal global %TypeInfo { ptr null, i8 -128, i8 0, i16 0, i32 24, ptr null, i32 0, i8 8, i8 0, i16 0, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }, !RelatedType !0, !Reflection !1 #0
@Unit.ti = external global %TypeInfo

; As in Queens.Doit, the element store runs conditionally. The array backing,
; start and length can all be read in the preheader once the receiver's
; extent is known. An argument of a static method has no receiver contract.
; STATIC-LABEL: define void @update(
; STATIC: entry:
; STATIC-NOT: = load
; STATIC: br label %loop
; STATIC: update.element:
; STATIC: load ptr addrspace(1)
; CHECK-LABEL: define void @update(
; CHECK: entry:
; CHECK-DAG: load ptr addrspace(1)
; CHECK-DAG: load i64
; CHECK-DAG: load i64
; CHECK: br label %loop
; CHECK: update.element:
; CHECK-NOT: = load
; CHECK: store i64
define void @update(ptr addrspace(1) %this, i64 %n) gc "cangjie" {
entry:
  %payload = getelementptr i8, ptr addrspace(1) %this, i64 8
  %base = getelementptr inbounds %View, ptr addrspace(1) %payload, i32 0, i32 0
  %start = getelementptr inbounds %View, ptr addrspace(1) %payload, i32 0, i32 1
  %len = getelementptr inbounds %View, ptr addrspace(1) %payload, i32 0, i32 2
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %cond = icmp slt i64 %i, %n
  br i1 %cond, label %update.element, label %latch
update.element:
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %this, ptr addrspace(1) %base)
  %offset = load i64, ptr addrspace(1) %start, align 1
  %length = load i64, ptr addrspace(1) %len, align 1
  %idx = add i64 %offset, %i
  %element = getelementptr inbounds %ArrayLayout.Int64, ptr addrspace(1) %a, i64 0, i32 1, i64 %idx
  store i64 %length, ptr addrspace(1) %element
  br label %latch
latch:
  %next = add i64 %i, 1
  %done = icmp eq i64 %next, 16
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; CHECK-LABEL: define void @static_method(ptr addrspace(1) %this)
define void @static_method(ptr addrspace(1) %this) gc "cangjie" {
  ret void
}

declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))

attributes #0 = { "CFileKlass" }
!pkg_info = !{!2}
!types = !{!1}
!0 = !{%Holder undef}
!1 = !{!"Holder.ti", !"", !3, !3, !4, !5, !6}
!2 = !{i32 1, !"", !"sample", !"sample", !"sample", !""}
!3 = !{}
!4 = !{!7}
!5 = !{!8}
!6 = !{!"public", !"none"}
!7 = !{!"update", !"Unit.ti", !"update", !3, !3, !6}
!8 = !{!"static_method", !"Unit.ti", !"static_method", !3, !3, !6}

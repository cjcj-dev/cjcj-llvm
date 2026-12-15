; RUN: opt --opaque-pointers -passes=cj-fill-metadata --cangjie-pipeline -verify-each -S %s | FileCheck %s

%TypeInfo = type { ptr, i8, i8, i16, i32, ptr, i32, i8, i8, i16, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr }
%ArrayLayout.refArray = type { i64, [0 x ptr addrspace(1)] }
%ArrayLayout.native = type { i64, [0 x ptr] }
@refs = global %TypeInfo { ptr null, i8 -126, i8 0, i16 0, i32 8, ptr null, i32 0, i8 8, i8 0, i16 0, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }, !RelatedType !0 #0
@native = global %TypeInfo { ptr null, i8 -126, i8 0, i16 0, i32 8, ptr null, i32 0, i8 8, i8 0, i16 0, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null, ptr null }, !RelatedType !1 #0
@root = internal global ptr addrspace(1) null, !GlobalVarType !2
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare void @llvm.cj.gcwrite.static.ref(ptr addrspace(1), ptr)

; CHECK: @refs = global %TypeInfo { ptr null, i8 -126, i8 1,
; CHECK: @native = global %TypeInfo { ptr null, i8 -126, i8 0,
; CHECK: @root = internal global ptr addrspace(1) null, {{.*}}!cjType [[TI:![0-9]+]]
define void @publish() gc "cangjie" {
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @refs, i32 8)
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %obj, ptr @root)
  ret void
}
attributes #0 = { "CFileKlass" }
!0 = !{%ArrayLayout.refArray undef}
!1 = !{%ArrayLayout.native undef}
!2 = !{}
; CHECK: [[TI]] = !{!"refs"}

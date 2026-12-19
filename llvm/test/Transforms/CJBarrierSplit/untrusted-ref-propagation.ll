; RUN: opt -passes=cj-barrier-split -S < %s | FileCheck %s
; RUN: opt -passes=cj-barrier-split -S < %s | FileCheck %s

; !untrusted_ref on a split gcread.struct / gcread.static.struct must propagate
; to every produced gcread.ref / gcread.static.ref. Struct type names containing
; "Option" or "enum" must NOT synthesize !untrusted_ref on their own.

%record = type { i8 addrspace(1)*, i8 addrspace(1)* }
%record.MyOption = type { i8 addrspace(1)*, i64 }
%record.MenuEnum = type { i8 addrspace(1)*, i64 }
%record.menu_enum = type { i8 addrspace(1)*, i64 }
%objlayout = type { i8*, %record }
%optlayout = type { i8*, %record.MyOption }
%enumlayout = type { i8*, %record.menu_enum }

@static_rec = external global %record
@static_opt = external global %record.MyOption

declare void @llvm.cj.gcread.struct(i8*, i8 addrspace(1)*, i8 addrspace(1)*, i64)
declare void @llvm.cj.gcread.static.struct(i8*, i8*, i64)

; CHECK-LABEL: define void @read_heap_untrusted(
; CHECK: load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* {{.*}}, !untrusted_ref [[UR:![0-9]+]]
; CHECK: load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* {{.*}}, !untrusted_ref [[UR]]
; CHECK-NOT: @llvm.cj.gcread.struct
; CHECK: ret void
define void @read_heap_untrusted(i8 addrspace(1)* %this) gc "cangjie" {
entry:
  %dst = alloca %record, align 8
  %0 = bitcast i8 addrspace(1)* %this to %objlayout addrspace(1)*
  %1 = getelementptr inbounds %objlayout, %objlayout addrspace(1)* %0, i64 0, i32 1
  %2 = bitcast %record addrspace(1)* %1 to i8 addrspace(1)*
  %3 = bitcast %record* %dst to i8*
  call void @llvm.cj.gcread.struct(i8* %3, i8 addrspace(1)* %this, i8 addrspace(1)* %2, i64 16), !untrusted_ref !0
  ret void
}

; CHECK-LABEL: define void @read_static_untrusted(
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.static.ref({{.*}}), {{.*}}!untrusted_ref [[UR]]
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.static.ref({{.*}}), {{.*}}!untrusted_ref [[UR]]
; CHECK-NOT: @llvm.cj.gcread.static.struct
; CHECK: ret void
define void @read_static_untrusted() gc "cangjie" {
entry:
  %dst = alloca %record, align 8
  %src = bitcast %record* @static_rec to i8*
  %dst8 = bitcast %record* %dst to i8*
  call void @llvm.cj.gcread.static.struct(i8* %dst8, i8* %src, i64 16), !untrusted_ref !0
  ret void
}

; Negative control: struct names containing "Option" or "enum" without
; !untrusted_ref on the struct barrier must NOT receive !untrusted_ref.
; CHECK-LABEL: define void @read_option_name_untagged(
; CHECK: load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*
; CHECK-NOT: !untrusted_ref
; CHECK: ret void
define void @read_option_name_untagged(i8 addrspace(1)* %this) gc "cangjie" {
entry:
  %dst = alloca %record.MyOption, align 8
  %0 = bitcast i8 addrspace(1)* %this to %optlayout addrspace(1)*
  %1 = getelementptr inbounds %optlayout, %optlayout addrspace(1)* %0, i64 0, i32 1
  %2 = bitcast %record.MyOption addrspace(1)* %1 to i8 addrspace(1)*
  %3 = bitcast %record.MyOption* %dst to i8*
  call void @llvm.cj.gcread.struct(i8* %3, i8 addrspace(1)* %this, i8 addrspace(1)* %2, i64 16)
  ret void
}

; CHECK-LABEL: define void @read_enum_name_untagged(
; CHECK: load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*
; CHECK-NOT: !untrusted_ref
; CHECK: ret void
define void @read_enum_name_untagged(i8 addrspace(1)* %this) gc "cangjie" {
entry:
  %dst = alloca %record.menu_enum, align 8
  %0 = bitcast i8 addrspace(1)* %this to %enumlayout addrspace(1)*
  %1 = getelementptr inbounds %enumlayout, %enumlayout addrspace(1)* %0, i64 0, i32 1
  %2 = bitcast %record.menu_enum addrspace(1)* %1 to i8 addrspace(1)*
  %3 = bitcast %record.menu_enum* %dst to i8*
  call void @llvm.cj.gcread.struct(i8* %3, i8 addrspace(1)* %this, i8 addrspace(1)* %2, i64 16)
  ret void
}

; CHECK-LABEL: define void @read_static_option_name_untagged(
; CHECK: call i8 addrspace(1)* @llvm.cj.gcread.static.ref(
; CHECK-NOT: !untrusted_ref
; CHECK: ret void
define void @read_static_option_name_untagged() gc "cangjie" {
entry:
  %dst = alloca %record.MyOption, align 8
  %src = bitcast %record.MyOption* @static_opt to i8*
  %dst8 = bitcast %record.MyOption* %dst to i8*
  call void @llvm.cj.gcread.static.struct(i8* %dst8, i8* %src, i64 16)
  ret void
}

; CHECK: [[UR]] = !{}
!0 = !{}

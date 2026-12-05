; RUN: llvm-as %s -o %t.bc
; RUN: llvm-dis %t.bc -o - | FileCheck %s --check-prefix=PRELINK
; RUN: llc -stop-after=cj-remove-type-keepers %t.bc -o - | FileCheck %s --implicit-check-not=0_for_keeping_some_types
; RUN: llc -filetype=obj %t.bc -o %t.o
; RUN: llvm-nm %t.o | FileCheck %s --check-prefix=OBJ --implicit-check-not=0_for_keeping_some_types

target triple = "x86_64-unknown-linux-gnu"

%NamedLayout = type { i8 addrspace(1)* }
%OtherLayout = type { i64 }

@used_elsewhere = internal global i32 42
@llvm.used = appending global [3 x i8*] [i8* bitcast (void ()* @"0_for_keeping_some_types" to i8*), i8* bitcast (void ()* @"0_for_keeping_some_types.1" to i8*), i8* bitcast (i32* @used_elsewhere to i8*)], section "llvm.metadata"

; PRELINK: %NamedLayout = type
; PRELINK: @llvm.used = appending global [3 x i8*]
; PRELINK: define private void @"0_for_keeping_some_types"()
; PRELINK: define private void @"0_for_keeping_some_types.1"()
; CHECK: @llvm.used = appending global [1 x i8*] [i8* bitcast (i32* @used_elsewhere to i8*)]
; CHECK-LABEL: define void @use_layout(
; CHECK: call void @CJ_MCC_WriteStructField({{.*}}i8* inttoptr (i64 -9223372036854775807 to i8*))
; OBJ-DAG: T use_layout
; OBJ-DAG: d used_elsewhere
define private void @"0_for_keeping_some_types"() noinline optnone {
  %unused = alloca %NamedLayout
  ret void
}

define private void @"0_for_keeping_some_types.1"() noinline optnone {
  %unused = alloca %OtherLayout
  ret void
}

; Only the keeper gives the bitcode reader a definition of %NamedLayout.
; The byte pointer cannot recover a named type through the copy operands.
define void @use_layout(i8 addrspace(1)* %base, i8 addrspace(1)* %dst,
                        i8* %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)* %base,
                                        i8 addrspace(1)* %dst,
                                        i8* %src, i64 8), !AggType !0
  ret void
}

declare void @llvm.cj.gcwrite.struct.p0i8(i8 addrspace(1)*,
                                         i8 addrspace(1)*, i8*, i64)
!0 = !{!"NamedLayout"}

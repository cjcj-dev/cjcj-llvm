; RUN: opt --cangjie-pipeline -passes=constmerge -S < %s | FileCheck %s

; Regression test: ConstantMerge must not merge Cangjie metadata constants
; across metadata section buckets or with ordinary .rodata constants, while
; still merging duplicates within the same bucket.

@.str.1 = private unnamed_addr constant [4 x i8] c"foo\00"
@.str.2 = private unnamed_addr constant [4 x i8] c"foo\00"

@r1.reflectStr = internal unnamed_addr constant [4 x i8] c"foo\00" #6
@r2.reflectStr = internal constant [4 x i8] c"foo\00" #6

@t1.name = private unnamed_addr constant [4 x i8] c"foo\00" #1
@t2.name = private unnamed_addr constant [4 x i8] c"foo\00" #1

@ti.1 = internal unnamed_addr constant [4 x i8] c"foo\00" #2
@ti.2 = internal unnamed_addr constant [4 x i8] c"foo\00" #2

@pkg1.packageInfo = internal unnamed_addr constant [4 x i8] c"foo\00" #7
@pkg2.packageInfo = internal unnamed_addr constant [4 x i8] c"foo\00" #7

@native.1 = internal unnamed_addr constant [4 x i8] c"foo\00" #3
@native.2 = internal unnamed_addr constant [4 x i8] c"foo\00" #3

@lit.1 = private unnamed_addr constant [4 x i8] c"foo\00" #4
@lit.2 = private unnamed_addr constant [4 x i8] c"foo\00" #4

@sdata.1 = private unnamed_addr constant [4 x i8] c"foo\00" #5
@sdata.2 = private unnamed_addr constant [4 x i8] c"foo\00" #5

; CHECK-NOT: @.str.1 =
; CHECK: @.str.2 = private unnamed_addr constant [4 x i8] c"foo\00"
; CHECK-NOT: @r2.reflectStr =
; CHECK: @r1.reflectStr = internal constant [4 x i8] c"foo\00" #0
; CHECK-NOT: @t1.name =
; CHECK: @t2.name = private unnamed_addr constant [4 x i8] c"foo\00" #1
; CHECK: @ti.1 = internal unnamed_addr constant [4 x i8] c"foo\00" #2
; CHECK: @ti.2 = internal unnamed_addr constant [4 x i8] c"foo\00" #2
; CHECK: @pkg1.packageInfo = internal unnamed_addr constant [4 x i8] c"foo\00" #3
; CHECK: @pkg2.packageInfo = internal unnamed_addr constant [4 x i8] c"foo\00" #3
; CHECK: @native.1 = internal unnamed_addr constant [4 x i8] c"foo\00" #4
; CHECK: @native.2 = internal unnamed_addr constant [4 x i8] c"foo\00" #4
; CHECK-NOT: @lit.1 =
; CHECK: @lit.2 = private unnamed_addr constant [4 x i8] c"foo\00" #5
; CHECK-NOT: @sdata.1 =
; CHECK: @sdata.2 = private unnamed_addr constant [4 x i8] c"foo\00" #6

declare void @use(ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr, ptr)

; CHECK-LABEL: define void @f()
; CHECK: call void @use(ptr @.str.2, ptr @.str.2, ptr @r1.reflectStr, ptr @r1.reflectStr, ptr @t2.name, ptr @t2.name, ptr @ti.1, ptr @ti.2, ptr @pkg1.packageInfo, ptr @pkg2.packageInfo, ptr @native.1, ptr @native.2, ptr @lit.2, ptr @lit.2, ptr @sdata.2, ptr @sdata.2)
define void @f() {
  call void @use(ptr @.str.1, ptr @.str.2,
                 ptr @r1.reflectStr, ptr @r2.reflectStr,
                 ptr @t1.name, ptr @t2.name,
                 ptr @ti.1, ptr @ti.2,
                 ptr @pkg1.packageInfo, ptr @pkg2.packageInfo,
                 ptr @native.1, ptr @native.2,
                 ptr @lit.1, ptr @lit.2,
                 ptr @sdata.1, ptr @sdata.2)
  ret void
}

attributes #0 = { "CFileReflect" }
attributes #1 = { "CJTypeName" }
attributes #2 = { "CFileKlass" }
attributes #3 = { "cj-native" }
attributes #4 = { "cjstring_literal" }
attributes #5 = { "cjstring_data" }
attributes #6 = { "CFileReflectStr" }
attributes #7 = { "CFileReflectPkgInfo" }

; RUN: opt -passes=slp-vectorizer -mcpu=skylake-avx512 -S < %s | FileCheck %s

; The Cangjie backend cannot lower masked gathers of references, or gathers
; through a vector of references, so SLP must keep these loads scalar.

target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

; CHECK-LABEL: @references(
; CHECK-NOT: @llvm.masked.gather
; CHECK-COUNT-16: load ptr addrspace(1), ptr addrspace(1)
; CHECK-NOT: @llvm.masked.gather
; CHECK: ret void
define void @references(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %ix) gc "cangjie" {
entry:
  br label %vector.body

vector.body:
  %index = phi i64 [ 0, %entry ], [ %index.next, %vector.body ]
  %0 = getelementptr inbounds nuw [8 x i8], ptr addrspace(1) %ix, i64 %index
  %1 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 32
  %2 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 64
  %3 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 96
  %wide.load = load <4 x i64>, ptr addrspace(1) %0, align 8
  %wide.load1 = load <4 x i64>, ptr addrspace(1) %1, align 8
  %wide.load2 = load <4 x i64>, ptr addrspace(1) %2, align 8
  %wide.load3 = load <4 x i64>, ptr addrspace(1) %3, align 8
  %4 = extractelement <4 x i64> %wide.load, i64 0
  %5 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %4
  %6 = extractelement <4 x i64> %wide.load, i64 1
  %7 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %6
  %8 = extractelement <4 x i64> %wide.load, i64 2
  %9 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %8
  %10 = extractelement <4 x i64> %wide.load, i64 3
  %11 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %10
  %12 = extractelement <4 x i64> %wide.load1, i64 0
  %13 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %12
  %14 = extractelement <4 x i64> %wide.load1, i64 1
  %15 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %14
  %16 = extractelement <4 x i64> %wide.load1, i64 2
  %17 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %16
  %18 = extractelement <4 x i64> %wide.load1, i64 3
  %19 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %18
  %20 = extractelement <4 x i64> %wide.load2, i64 0
  %21 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %20
  %22 = extractelement <4 x i64> %wide.load2, i64 1
  %23 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %22
  %24 = extractelement <4 x i64> %wide.load2, i64 2
  %25 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %24
  %26 = extractelement <4 x i64> %wide.load2, i64 3
  %27 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %26
  %28 = extractelement <4 x i64> %wide.load3, i64 0
  %29 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %28
  %30 = extractelement <4 x i64> %wide.load3, i64 1
  %31 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %30
  %32 = extractelement <4 x i64> %wide.load3, i64 2
  %33 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %32
  %34 = extractelement <4 x i64> %wide.load3, i64 3
  %35 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %34
  %36 = getelementptr inbounds nuw [8 x i8], ptr addrspace(1) %dst, i64 %index
  %37 = load ptr addrspace(1), ptr addrspace(1) %5, align 8
  %38 = load ptr addrspace(1), ptr addrspace(1) %7, align 8
  %39 = load ptr addrspace(1), ptr addrspace(1) %9, align 8
  %40 = load ptr addrspace(1), ptr addrspace(1) %11, align 8
  %41 = insertelement <4 x ptr addrspace(1)> poison, ptr addrspace(1) %37, i64 0
  %42 = insertelement <4 x ptr addrspace(1)> %41, ptr addrspace(1) %38, i64 1
  %43 = insertelement <4 x ptr addrspace(1)> %42, ptr addrspace(1) %39, i64 2
  %44 = insertelement <4 x ptr addrspace(1)> %43, ptr addrspace(1) %40, i64 3
  %45 = load ptr addrspace(1), ptr addrspace(1) %13, align 8
  %46 = load ptr addrspace(1), ptr addrspace(1) %15, align 8
  %47 = load ptr addrspace(1), ptr addrspace(1) %17, align 8
  %48 = load ptr addrspace(1), ptr addrspace(1) %19, align 8
  %49 = insertelement <4 x ptr addrspace(1)> poison, ptr addrspace(1) %45, i64 0
  %50 = insertelement <4 x ptr addrspace(1)> %49, ptr addrspace(1) %46, i64 1
  %51 = insertelement <4 x ptr addrspace(1)> %50, ptr addrspace(1) %47, i64 2
  %52 = insertelement <4 x ptr addrspace(1)> %51, ptr addrspace(1) %48, i64 3
  %53 = load ptr addrspace(1), ptr addrspace(1) %21, align 8
  %54 = load ptr addrspace(1), ptr addrspace(1) %23, align 8
  %55 = load ptr addrspace(1), ptr addrspace(1) %25, align 8
  %56 = load ptr addrspace(1), ptr addrspace(1) %27, align 8
  %57 = insertelement <4 x ptr addrspace(1)> poison, ptr addrspace(1) %53, i64 0
  %58 = insertelement <4 x ptr addrspace(1)> %57, ptr addrspace(1) %54, i64 1
  %59 = insertelement <4 x ptr addrspace(1)> %58, ptr addrspace(1) %55, i64 2
  %60 = insertelement <4 x ptr addrspace(1)> %59, ptr addrspace(1) %56, i64 3
  %61 = load ptr addrspace(1), ptr addrspace(1) %29, align 8
  %62 = load ptr addrspace(1), ptr addrspace(1) %31, align 8
  %63 = load ptr addrspace(1), ptr addrspace(1) %33, align 8
  %64 = load ptr addrspace(1), ptr addrspace(1) %35, align 8
  %65 = insertelement <4 x ptr addrspace(1)> poison, ptr addrspace(1) %61, i64 0
  %66 = insertelement <4 x ptr addrspace(1)> %65, ptr addrspace(1) %62, i64 1
  %67 = insertelement <4 x ptr addrspace(1)> %66, ptr addrspace(1) %63, i64 2
  %68 = insertelement <4 x ptr addrspace(1)> %67, ptr addrspace(1) %64, i64 3
  %69 = getelementptr inbounds nuw i8, ptr addrspace(1) %36, i64 32
  %70 = getelementptr inbounds nuw i8, ptr addrspace(1) %36, i64 64
  %71 = getelementptr inbounds nuw i8, ptr addrspace(1) %36, i64 96
  store <4 x ptr addrspace(1)> %44, ptr addrspace(1) %36, align 8
  store <4 x ptr addrspace(1)> %52, ptr addrspace(1) %69, align 8
  store <4 x ptr addrspace(1)> %60, ptr addrspace(1) %70, align 8
  store <4 x ptr addrspace(1)> %68, ptr addrspace(1) %71, align 8
  %index.next = add nuw i64 %index, 16
  %72 = icmp eq i64 %index.next, 1024
  br i1 %72, label %exit, label %vector.body

exit:
  ret void
}

; CHECK-LABEL: @integers_through_references(
; CHECK-NOT: @llvm.masked.gather
; CHECK-COUNT-16: load i64, ptr addrspace(1)
; CHECK-NOT: @llvm.masked.gather
; CHECK: ret void
define void @integers_through_references(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %ix) gc "cangjie" {
entry:
  br label %vector.body

vector.body:
  %index = phi i64 [ 0, %entry ], [ %index.next, %vector.body ]
  %0 = getelementptr inbounds nuw [8 x i8], ptr addrspace(1) %ix, i64 %index
  %1 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 32
  %2 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 64
  %3 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 96
  %wide.load = load <4 x i64>, ptr addrspace(1) %0, align 8
  %wide.load1 = load <4 x i64>, ptr addrspace(1) %1, align 8
  %wide.load2 = load <4 x i64>, ptr addrspace(1) %2, align 8
  %wide.load3 = load <4 x i64>, ptr addrspace(1) %3, align 8
  %4 = extractelement <4 x i64> %wide.load, i64 0
  %5 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %4
  %6 = extractelement <4 x i64> %wide.load, i64 1
  %7 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %6
  %8 = extractelement <4 x i64> %wide.load, i64 2
  %9 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %8
  %10 = extractelement <4 x i64> %wide.load, i64 3
  %11 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %10
  %12 = extractelement <4 x i64> %wide.load1, i64 0
  %13 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %12
  %14 = extractelement <4 x i64> %wide.load1, i64 1
  %15 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %14
  %16 = extractelement <4 x i64> %wide.load1, i64 2
  %17 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %16
  %18 = extractelement <4 x i64> %wide.load1, i64 3
  %19 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %18
  %20 = extractelement <4 x i64> %wide.load2, i64 0
  %21 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %20
  %22 = extractelement <4 x i64> %wide.load2, i64 1
  %23 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %22
  %24 = extractelement <4 x i64> %wide.load2, i64 2
  %25 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %24
  %26 = extractelement <4 x i64> %wide.load2, i64 3
  %27 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %26
  %28 = extractelement <4 x i64> %wide.load3, i64 0
  %29 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %28
  %30 = extractelement <4 x i64> %wide.load3, i64 1
  %31 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %30
  %32 = extractelement <4 x i64> %wide.load3, i64 2
  %33 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %32
  %34 = extractelement <4 x i64> %wide.load3, i64 3
  %35 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %34
  %36 = getelementptr inbounds nuw [8 x i8], ptr addrspace(1) %dst, i64 %index
  %37 = load i64, ptr addrspace(1) %5, align 8
  %38 = load i64, ptr addrspace(1) %7, align 8
  %39 = load i64, ptr addrspace(1) %9, align 8
  %40 = load i64, ptr addrspace(1) %11, align 8
  %41 = insertelement <4 x i64> poison, i64 %37, i64 0
  %42 = insertelement <4 x i64> %41, i64 %38, i64 1
  %43 = insertelement <4 x i64> %42, i64 %39, i64 2
  %44 = insertelement <4 x i64> %43, i64 %40, i64 3
  %45 = load i64, ptr addrspace(1) %13, align 8
  %46 = load i64, ptr addrspace(1) %15, align 8
  %47 = load i64, ptr addrspace(1) %17, align 8
  %48 = load i64, ptr addrspace(1) %19, align 8
  %49 = insertelement <4 x i64> poison, i64 %45, i64 0
  %50 = insertelement <4 x i64> %49, i64 %46, i64 1
  %51 = insertelement <4 x i64> %50, i64 %47, i64 2
  %52 = insertelement <4 x i64> %51, i64 %48, i64 3
  %53 = load i64, ptr addrspace(1) %21, align 8
  %54 = load i64, ptr addrspace(1) %23, align 8
  %55 = load i64, ptr addrspace(1) %25, align 8
  %56 = load i64, ptr addrspace(1) %27, align 8
  %57 = insertelement <4 x i64> poison, i64 %53, i64 0
  %58 = insertelement <4 x i64> %57, i64 %54, i64 1
  %59 = insertelement <4 x i64> %58, i64 %55, i64 2
  %60 = insertelement <4 x i64> %59, i64 %56, i64 3
  %61 = load i64, ptr addrspace(1) %29, align 8
  %62 = load i64, ptr addrspace(1) %31, align 8
  %63 = load i64, ptr addrspace(1) %33, align 8
  %64 = load i64, ptr addrspace(1) %35, align 8
  %65 = insertelement <4 x i64> poison, i64 %61, i64 0
  %66 = insertelement <4 x i64> %65, i64 %62, i64 1
  %67 = insertelement <4 x i64> %66, i64 %63, i64 2
  %68 = insertelement <4 x i64> %67, i64 %64, i64 3
  %69 = getelementptr inbounds nuw i8, ptr addrspace(1) %36, i64 32
  %70 = getelementptr inbounds nuw i8, ptr addrspace(1) %36, i64 64
  %71 = getelementptr inbounds nuw i8, ptr addrspace(1) %36, i64 96
  store <4 x i64> %44, ptr addrspace(1) %36, align 8
  store <4 x i64> %52, ptr addrspace(1) %69, align 8
  store <4 x i64> %60, ptr addrspace(1) %70, align 8
  store <4 x i64> %68, ptr addrspace(1) %71, align 8
  %index.next = add nuw i64 %index, 16
  %72 = icmp eq i64 %index.next, 1024
  br i1 %72, label %exit, label %vector.body

exit:
  ret void
}

; Functions without the Cangjie GC are unaffected.
; CHECK-LABEL: @references_no_gc(
; CHECK-COUNT-4: call <4 x ptr addrspace(1)> @llvm.masked.gather
; CHECK: ret void
define void @references_no_gc(ptr addrspace(1) noalias %dst, ptr addrspace(1) noalias %src, ptr addrspace(1) noalias %ix) {
entry:
  br label %vector.body

vector.body:
  %index = phi i64 [ 0, %entry ], [ %index.next, %vector.body ]
  %0 = getelementptr inbounds nuw [8 x i8], ptr addrspace(1) %ix, i64 %index
  %1 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 32
  %2 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 64
  %3 = getelementptr inbounds nuw i8, ptr addrspace(1) %0, i64 96
  %wide.load = load <4 x i64>, ptr addrspace(1) %0, align 8
  %wide.load1 = load <4 x i64>, ptr addrspace(1) %1, align 8
  %wide.load2 = load <4 x i64>, ptr addrspace(1) %2, align 8
  %wide.load3 = load <4 x i64>, ptr addrspace(1) %3, align 8
  %4 = extractelement <4 x i64> %wide.load, i64 0
  %5 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %4
  %6 = extractelement <4 x i64> %wide.load, i64 1
  %7 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %6
  %8 = extractelement <4 x i64> %wide.load, i64 2
  %9 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %8
  %10 = extractelement <4 x i64> %wide.load, i64 3
  %11 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %10
  %12 = extractelement <4 x i64> %wide.load1, i64 0
  %13 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %12
  %14 = extractelement <4 x i64> %wide.load1, i64 1
  %15 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %14
  %16 = extractelement <4 x i64> %wide.load1, i64 2
  %17 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %16
  %18 = extractelement <4 x i64> %wide.load1, i64 3
  %19 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %18
  %20 = extractelement <4 x i64> %wide.load2, i64 0
  %21 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %20
  %22 = extractelement <4 x i64> %wide.load2, i64 1
  %23 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %22
  %24 = extractelement <4 x i64> %wide.load2, i64 2
  %25 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %24
  %26 = extractelement <4 x i64> %wide.load2, i64 3
  %27 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %26
  %28 = extractelement <4 x i64> %wide.load3, i64 0
  %29 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %28
  %30 = extractelement <4 x i64> %wide.load3, i64 1
  %31 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %30
  %32 = extractelement <4 x i64> %wide.load3, i64 2
  %33 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %32
  %34 = extractelement <4 x i64> %wide.load3, i64 3
  %35 = getelementptr inbounds [8 x i8], ptr addrspace(1) %src, i64 %34
  %36 = getelementptr inbounds nuw [8 x i8], ptr addrspace(1) %dst, i64 %index
  %37 = load ptr addrspace(1), ptr addrspace(1) %5, align 8
  %38 = load ptr addrspace(1), ptr addrspace(1) %7, align 8
  %39 = load ptr addrspace(1), ptr addrspace(1) %9, align 8
  %40 = load ptr addrspace(1), ptr addrspace(1) %11, align 8
  %41 = insertelement <4 x ptr addrspace(1)> poison, ptr addrspace(1) %37, i64 0
  %42 = insertelement <4 x ptr addrspace(1)> %41, ptr addrspace(1) %38, i64 1
  %43 = insertelement <4 x ptr addrspace(1)> %42, ptr addrspace(1) %39, i64 2
  %44 = insertelement <4 x ptr addrspace(1)> %43, ptr addrspace(1) %40, i64 3
  %45 = load ptr addrspace(1), ptr addrspace(1) %13, align 8
  %46 = load ptr addrspace(1), ptr addrspace(1) %15, align 8
  %47 = load ptr addrspace(1), ptr addrspace(1) %17, align 8
  %48 = load ptr addrspace(1), ptr addrspace(1) %19, align 8
  %49 = insertelement <4 x ptr addrspace(1)> poison, ptr addrspace(1) %45, i64 0
  %50 = insertelement <4 x ptr addrspace(1)> %49, ptr addrspace(1) %46, i64 1
  %51 = insertelement <4 x ptr addrspace(1)> %50, ptr addrspace(1) %47, i64 2
  %52 = insertelement <4 x ptr addrspace(1)> %51, ptr addrspace(1) %48, i64 3
  %53 = load ptr addrspace(1), ptr addrspace(1) %21, align 8
  %54 = load ptr addrspace(1), ptr addrspace(1) %23, align 8
  %55 = load ptr addrspace(1), ptr addrspace(1) %25, align 8
  %56 = load ptr addrspace(1), ptr addrspace(1) %27, align 8
  %57 = insertelement <4 x ptr addrspace(1)> poison, ptr addrspace(1) %53, i64 0
  %58 = insertelement <4 x ptr addrspace(1)> %57, ptr addrspace(1) %54, i64 1
  %59 = insertelement <4 x ptr addrspace(1)> %58, ptr addrspace(1) %55, i64 2
  %60 = insertelement <4 x ptr addrspace(1)> %59, ptr addrspace(1) %56, i64 3
  %61 = load ptr addrspace(1), ptr addrspace(1) %29, align 8
  %62 = load ptr addrspace(1), ptr addrspace(1) %31, align 8
  %63 = load ptr addrspace(1), ptr addrspace(1) %33, align 8
  %64 = load ptr addrspace(1), ptr addrspace(1) %35, align 8
  %65 = insertelement <4 x ptr addrspace(1)> poison, ptr addrspace(1) %61, i64 0
  %66 = insertelement <4 x ptr addrspace(1)> %65, ptr addrspace(1) %62, i64 1
  %67 = insertelement <4 x ptr addrspace(1)> %66, ptr addrspace(1) %63, i64 2
  %68 = insertelement <4 x ptr addrspace(1)> %67, ptr addrspace(1) %64, i64 3
  %69 = getelementptr inbounds nuw i8, ptr addrspace(1) %36, i64 32
  %70 = getelementptr inbounds nuw i8, ptr addrspace(1) %36, i64 64
  %71 = getelementptr inbounds nuw i8, ptr addrspace(1) %36, i64 96
  store <4 x ptr addrspace(1)> %44, ptr addrspace(1) %36, align 8
  store <4 x ptr addrspace(1)> %52, ptr addrspace(1) %69, align 8
  store <4 x ptr addrspace(1)> %60, ptr addrspace(1) %70, align 8
  store <4 x ptr addrspace(1)> %68, ptr addrspace(1) %71, align 8
  %index.next = add nuw i64 %index, 16
  %72 = icmp eq i64 %index.next, 1024
  br i1 %72, label %exit, label %vector.body

exit:
  ret void
}

; RUN: opt -passes=cj-ir-verifier -disable-output %s

%"record.std.core:String" = type { i8 addrspace(1)*, i32, i32 }
%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, i8*, i8*, i8*, i8* }
%StringData = type { i8*, i64, [4 x i8] }
%ArrayBase = type { i8*, i64 }
%ArrayLayout.UInt8 = type { %ArrayBase, [0 x i8] }

@"RawArray<UInt8>.ti" = external global %TypeInfo, !RelatedType !0
@data = private constant %StringData { i8* bitcast (%TypeInfo* @"RawArray<UInt8>.ti" to i8*), i64 4, [4 x i8] c"abcd" } #1
@literal = private constant %"record.std.core:String" { i8 addrspace(1)* addrspacecast (i8* bitcast (%StringData* @data to i8*) to i8 addrspace(1)*), i32 1, i32 2 } #2

define void @target(%"record.std.core:String"* noalias sret(%"record.std.core:String") %out) gc "cangjie" {
entry:
  %dst = bitcast %"record.std.core:String"* %out to i8*
  %src = bitcast %"record.std.core:String"* @literal to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %dst, i8* %src, i64 16, i1 false)
  ret void
}

declare void @llvm.memcpy.p0i8.p0i8.i64(i8*, i8*, i64, i1)
!0 = !{%ArrayLayout.UInt8 undef}
attributes #1 = { "cjstring_data" }
attributes #2 = { "cjstring_literal" }

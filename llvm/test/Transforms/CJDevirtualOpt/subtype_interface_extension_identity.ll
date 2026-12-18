; RUN: opt '-passes=cj-devirtual-opt' --cangjie-pipeline -S < %s | FileCheck %s
;
; CJ_MCC_IsSubType(K0, I) with an interface I is folded to true when the
; extension def "<origin K0>_ed_<origin I>" exists. The origin names drop the
; type arguments of generic instances (A<Int64> -> "default:A<T>",
; I<String> -> "default:I<T>"), so the extension def found only proves the
; subtype relation if its interface is exactly the queried TypeInfo. For a
; generic interface the def stores an interface function instead
; (IS_INTERFACE_TI == 0) and nothing can be concluded at compile time.

%TypeTemplate = type { i8*, i8, i8, i16, i16, i8*, i8*, i8*, i8*, %ExtensionDef**, i16 }
%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, %ExtensionDef**, i8*, i8* }
%ExtensionDef = type { i32, i8, i8, i16, i8*, i8*, i8*, i8* }

@"std.core:Object.ti" = external global %TypeInfo

; class A<T>, instantiated as A<Int64>.
@"default:A.tt" = internal global %TypeTemplate { i8* null, i8 -128, i8 0, i16 0, i16 1, i8* null, i8* null, i8* null, i8* null, %ExtensionDef** null, i16 0 }
@"default:A<Int64>.ti" = internal global %TypeInfo { i8* null, i8 -128, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* null, i8* null, %TypeInfo* @"std.core:Object.ti", %ExtensionDef** null, i8* null, i8* null } #0

; interface I<T>, instantiated as I<Int64> and I<String>.
@"default:I.tt" = internal global %TypeTemplate { i8* null, i8 -127, i8 0, i16 0, i16 1, i8* null, i8* null, i8* null, i8* null, %ExtensionDef** null, i16 0 }
@"default:I<Int64>.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:I.tt" to i8*), i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:I<String>.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:I.tt" to i8*), i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0

; extend<T> A<T> <: I<T>: the interface is computed by an interface function.
@"default:A<T>_ed_default:I<T>" = internal global %ExtensionDef { i32 1, i8 0, i8 0, i16 0, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* bitcast (i8* (i32, %TypeInfo**)* @"default:A<T>_ed_default:I<T>_iFn" to i8*), i8* null, i8* null }

; interface J<T>; the extension def found by origin name names J<Int64> only.
@"default:J.tt" = internal global %TypeTemplate { i8* null, i8 -127, i8 0, i16 0, i16 1, i8* null, i8* null, i8* null, i8* null, %ExtensionDef** null, i16 0 }
@"default:J<Int64>.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:J.tt" to i8*), i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:J<String>.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 1, i16 0, i32* null, i8* bitcast (%TypeTemplate* @"default:J.tt" to i8*), i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null } #0
@"default:A<T>_ed_default:J<T>" = internal global %ExtensionDef { i32 1, i8 1, i8 0, i16 0, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* bitcast (%TypeInfo* @"default:J<Int64>.ti" to i8*), i8* null, i8* null }

; non-generic interface K: extend<T> A<T> <: K.
@"default:K.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null }
@"default:A<T>_ed_default:K" = internal global %ExtensionDef { i32 1, i8 1, i8 0, i16 0, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* bitcast (%TypeInfo* @"default:K.ti" to i8*), i8* null, i8* null }

; non-generic interface L: extend<T> A<T> <: L where T <: ...
@"default:L.ti" = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 0, i8* null, i32 0, i8 1, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, %ExtensionDef** null, i8* null, i8* null }
@"default:A<T>_ed_default:L" = internal global %ExtensionDef { i32 1, i8 1, i8 0, i16 0, i8* bitcast (%TypeTemplate* @"default:A.tt" to i8*), i8* bitcast (%TypeInfo* @"default:L.ti" to i8*), i8* bitcast (i1 (i32, %TypeInfo**)* @"default:A<T>_ed_default:L_wFn" to i8*), i8* null }

; A<Int64> <: I<String> is false at runtime: the generic extension def proves
; nothing about this particular instantiation of I.
; CHECK-LABEL: define i1 @generic_interface_fn(
; CHECK: [[R:%.*]] = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:I<String>.ti" to i8*))
; CHECK-NEXT: ret i1 [[R]]
define i1 @generic_interface_fn() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:I<String>.ti" to i8*))
  ret i1 %r
}

; The extension def is for J<Int64>, the query is for J<String>.
; CHECK-LABEL: define i1 @other_interface_instance(
; CHECK: [[R:%.*]] = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:J<String>.ti" to i8*))
; CHECK-NEXT: ret i1 [[R]]
define i1 @other_interface_instance() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:J<String>.ti" to i8*))
  ret i1 %r
}

; The extension def names exactly the queried interface and has no where
; condition: still folded.
; CHECK-LABEL: define i1 @concrete_interface(
; CHECK-NOT: call i1 @CJ_MCC_IsSubType
; CHECK: ret i1 true
define i1 @concrete_interface() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:K.ti" to i8*))
  ret i1 %r
}

; A where condition keeps the runtime check.
; CHECK-LABEL: define i1 @where_condition(
; CHECK: [[R:%.*]] = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:L.ti" to i8*))
; CHECK-NEXT: ret i1 [[R]]
define i1 @where_condition() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @"default:A<Int64>.ti" to i8*), i8* bitcast (%TypeInfo* @"default:L.ti" to i8*))
  ret i1 %r
}

define private i8* @"default:A<T>_ed_default:I<T>_iFn"(i32 %n, %TypeInfo** %args) {
  ret i8* null
}

define private i1 @"default:A<T>_ed_default:L_wFn"(i32 %n, %TypeInfo** %args) {
  ret i1 false
}

declare i1 @CJ_MCC_IsSubType(i8*, i8*)

attributes #0 = { "CFileKlass" }

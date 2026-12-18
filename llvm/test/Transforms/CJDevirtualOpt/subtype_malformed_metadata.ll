; RUN: opt '-passes=cj-devirtual-opt' --cangjie-pipeline -S < %s | FileCheck %s
;
; Invalid metadata must leave the runtime subtype check in place. In
; particular, the interface name does not have a .ti suffix and the nested
; function type is not a supported compile-time subtype relation.

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, i8**, i8*, i8* }

@bad_interface = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }
@I.ti = internal global %TypeInfo { i8* null, i8 -127, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }

@F0.ti = internal global %TypeInfo { i8* null, i8 -125, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }
@F1.ti = internal global %TypeInfo { i8* null, i8 -125, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 0, i16 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }
@CF0.ti = internal global %TypeInfo { i8* null, i8 19, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 1, i16 0, i32* null, i8* null, i8* bitcast ([1 x %TypeInfo*]* @CF0.args to i8*), i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }
@CF1.ti = internal global %TypeInfo { i8* null, i8 19, i8 0, i16 0, i32 8, i8* null, i32 0, i8 8, i8 1, i16 0, i32* null, i8* null, i8* bitcast ([1 x %TypeInfo*]* @CF1.args to i8*), i8* null, %TypeInfo* null, i8** null, i8* null, i8* null }
@CF0.args = private constant [1 x %TypeInfo*] [%TypeInfo* @F0.ti]
@CF1.args = private constant [1 x %TypeInfo*] [%TypeInfo* @F1.ti]

; CHECK-LABEL: define i1 @malformed_interface(
; CHECK: call i1 @CJ_MCC_IsSubType
define i1 @malformed_interface() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @bad_interface to i8*), i8* bitcast (%TypeInfo* @I.ti to i8*))
  ret i1 %r
}

; CHECK-LABEL: define i1 @nested_function(
; CHECK: call i1 @CJ_MCC_IsSubType
define i1 @nested_function() {
  %r = call i1 @CJ_MCC_IsSubType(i8* bitcast (%TypeInfo* @CF0.ti to i8*), i8* bitcast (%TypeInfo* @CF1.ti to i8*))
  ret i1 %r
}

declare i1 @CJ_MCC_IsSubType(i8*, i8*)

%{
#include "ast.h"

#include <stdio.h>
#include <stdlib.h>

int yylex(void);
void yyerror(const char *message);

ASTNode *parser_root = NULL;

static ASTNode *make_node(const char *kind, const char *value, ASTNode *left, ASTNode *right) {
    ASTNode *node = ast_create(kind, value, left, right);
    if (!node) {
        fputs("parser: out of memory\n", stderr);
        exit(EXIT_FAILURE);
    }
    return node;
}

static ASTNode *make_leaf(const char *kind, const char *value) {
    return make_node(kind, value, NULL, NULL);
}

/* Store a sequence as a binary tree: each List node links old items and the
 * newly added item. This keeps the AST API small (only left/right children). */
static ASTNode *append_node(ASTNode *list, ASTNode *item) {
    if (!list) return item;
    if (!item) return list;
    return make_node("List", NULL, list, item);
}

static void print_ast(const ASTNode *node, unsigned int depth) {
    if (!node) return;
    for (unsigned int i = 0; i < depth; ++i) fputs("  ", stdout);
    printf("%s", node->kind ? node->kind : "Node");
    if (node->value) printf(": %s", node->value);
    putchar('\n');
    print_ast(node->left, depth + 1);
    print_ast(node->right, depth + 1);
}

void yyerror(const char *message) {
    fprintf(stderr, "Syntax error: %s\n", message);
}
%}

%define parse.error detailed
%define parse.lac full

%union {
    char *text;
    ASTNode *node;
}

/* The scanner returns these token IDs. Text tokens carry an allocated,
 * NUL-terminated lexeme in yylval.text. Punctuation uses character tokens. */
%token <text> IDENTIFIER NUMBER STRING_LITERAL CHAR_LITERAL PREPROCESSOR
%token INT FLOAT DOUBLE CHAR BOOL BOOLEAN VOID STRING_TYPE
%token CLASS PUBLIC PRIVATE PROTECTED STATIC CONST FINAL
%token IF ELSE WHILE FOR RETURN BREAK CONTINUE NEW
%token TRUE FALSE
%token USING NAMESPACE
%token PRINTF SCANF COUT CIN ENDL
%token SYSTEM OUT PRINT PRINTLN
%token INC DEC
%token OR_OR AND_AND EQ NE LE GE
%token SHL SHR ADD_ASSIGN SUB_ASSIGN MUL_ASSIGN DIV_ASSIGN MOD_ASSIGN

%type <node> translation_unit external_list external_declaration
%type <node> modifiers_opt modifier class_declaration class_members class_member
%type <node> member_modifiers class_member_declaration
%type <node> type_spec array_suffix_opt array_suffix
%type <node> parameter_list_opt parameter_list parameter declaration declarator_list
%type <node> declarator initializer_opt compound_statement statement_list statement
%type <node> optional_expression expression assignment_expression logical_or_expression
%type <node> logical_and_expression equality_expression relational_expression
%type <node> additive_expression multiplicative_expression unary_expression
%type <node> postfix_expression primary_expression argument_list_opt argument_list
%type <node> for_initializer print_arguments_opt print_arguments print_stream_tail print_item
%type <node> input_targets input_target

/* A grammar action builds one AST node. $1, $2, etc. are the rule's input
 * symbols; $$ is the result passed to the rule above it. */

%precedence IF_WITHOUT_ELSE
%precedence ELSE

%destructor { free($$); } <text>
%destructor { ast_destroy($$); } <node>

%%

/* A program is a list of top-level declarations. */

translation_unit
    : external_list
      {
          parser_root = make_node("Program", NULL, $1, NULL);
          $$ = parser_root;
      }
    ;

external_list
    : %empty                         { $$ = NULL; }
    | external_list external_declaration { $$ = append_node($1, $2); }
    ;

/* A top-level item can be a directive, using statement, class, function,
 * or global variable declaration. */
external_declaration
    : PREPROCESSOR                   { $$ = make_leaf("Directive", $1); free($1); }
    | USING NAMESPACE IDENTIFIER ';' { $$ = make_leaf("UsingNamespace", $3); free($3); }
    | class_declaration              { $$ = $1; }
    | modifiers_opt type_spec IDENTIFIER '(' parameter_list_opt ')' compound_statement
      {
          ASTNode *function = make_node("Function", $3, $5, $7);
          $$ = make_node("FunctionDeclaration", NULL, $2, function);
          if ($1) $$ = make_node("ModifiedDeclaration", NULL, $1, $$);
          free($3);
      }
    | modifiers_opt declaration      {
          $$ = $2;
          if ($1) $$ = make_node("ModifiedDeclaration", NULL, $1, $$);
      }
    ;

/* Modifiers such as public/static can appear before declarations. */
modifiers_opt
    : %empty                         { $$ = NULL; }
    | modifiers_opt modifier        { $$ = append_node($1, $2); }
    ;

modifier
    : PUBLIC                         { $$ = make_leaf("Modifier", "public"); }
    | PRIVATE                        { $$ = make_leaf("Modifier", "private"); }
    | PROTECTED                      { $$ = make_leaf("Modifier", "protected"); }
    | STATIC                         { $$ = make_leaf("Modifier", "static"); }
    | CONST                          { $$ = make_leaf("Modifier", "const"); }
    | FINAL                          { $$ = make_leaf("Modifier", "final"); }
    ;

/* Classes contain fields, methods, and access labels such as public:. */
class_declaration
    : modifiers_opt CLASS IDENTIFIER '{' class_members '}' ';'
      {
          ASTNode *class_node = make_node("Class", $3, $5, NULL);
          $$ = $1 ? make_node("ModifiedDeclaration", NULL, $1, class_node) : class_node;
          free($3);
      }
    | modifiers_opt CLASS IDENTIFIER '{' class_members '}'
      {
          ASTNode *class_node = make_node("Class", $3, $5, NULL);
          $$ = $1 ? make_node("ModifiedDeclaration", NULL, $1, class_node) : class_node;
          free($3);
      }
    ;

class_members
    : %empty                         { $$ = NULL; }
    | class_members class_member     { $$ = append_node($1, $2); }
    ;

class_member
    : PUBLIC ':'                     { $$ = make_leaf("AccessLabel", "public"); }
    | PRIVATE ':'                    { $$ = make_leaf("AccessLabel", "private"); }
    | PROTECTED ':'                  { $$ = make_leaf("AccessLabel", "protected"); }
  | class_member_declaration       { $$ = $1; }
  ;

/* Members need a separate rule so public: is not confused with public
 * methods. Member modifiers are non-empty, so Bison can distinguish them
 * from access labels by looking at the token after the modifier. */
member_modifiers
  : modifier                       { $$ = $1; }
  | member_modifiers modifier      { $$ = append_node($1, $2); }
  ;

class_member_declaration
  : type_spec IDENTIFIER '(' parameter_list_opt ')' compound_statement
    {
      ASTNode *function = make_node("Function", $2, $4, $6);
      $$ = make_node("FunctionDeclaration", NULL, $1, function);
      free($2);
    }
  | type_spec declarator_list ';'  { $$ = make_node("Declaration", NULL, $1, $2); }
  | member_modifiers type_spec IDENTIFIER '(' parameter_list_opt ')' compound_statement
    {
      ASTNode *function = make_node("Function", $3, $5, $7);
      ASTNode *decl = make_node("FunctionDeclaration", NULL, $2, function);
      $$ = make_node("ModifiedDeclaration", NULL, $1, decl);
      free($3);
    }
  | member_modifiers type_spec declarator_list ';'
    {
      ASTNode *decl = make_node("Declaration", NULL, $2, $3);
      $$ = make_node("ModifiedDeclaration", NULL, $1, decl);
    }
    ;

/* Types, parameters, and variable declarations */
type_spec
    : INT                            { $$ = make_leaf("Type", "int"); }
    | FLOAT                          { $$ = make_leaf("Type", "float"); }
    | DOUBLE                         { $$ = make_leaf("Type", "double"); }
    | CHAR                           { $$ = make_leaf("Type", "char"); }
    | BOOL                           { $$ = make_leaf("Type", "bool"); }
    | BOOLEAN                        { $$ = make_leaf("Type", "boolean"); }
    | VOID                           { $$ = make_leaf("Type", "void"); }
    | STRING_TYPE                    { $$ = make_leaf("Type", "string"); }
    | IDENTIFIER                     { $$ = make_leaf("Type", $1); free($1); }
    ;

array_suffix_opt
    : %empty                         { $$ = NULL; }
    | array_suffix_opt array_suffix  { $$ = append_node($1, $2); }
    ;

array_suffix
    : '[' optional_expression ']'    { $$ = make_node("ArrayDimension", NULL, $2, NULL); }
    ;

parameter_list_opt
    : %empty                         { $$ = NULL; }
    | VOID                           { $$ = NULL; }
    | parameter_list                 { $$ = $1; }
    ;

parameter_list
    : parameter                      { $$ = $1; }
    | parameter_list ',' parameter   { $$ = append_node($1, $3); }
    ;

parameter
    : type_spec array_suffix_opt IDENTIFIER array_suffix_opt
      {
          ASTNode *name = make_leaf("Identifier", $3);
          ASTNode *arrays = append_node($2, $4);
          ASTNode *parameter_node = make_node("Parameter", NULL, name, arrays);
          $$ = make_node("TypedParameter", NULL, $1, parameter_node);
          free($3);
      }
    ;

declaration
    : type_spec declarator_list ';'  { $$ = make_node("Declaration", NULL, $1, $2); }
    ;

declarator_list
    : declarator                     { $$ = $1; }
    | declarator_list ',' declarator { $$ = append_node($1, $3); }
    ;

declarator
    : IDENTIFIER array_suffix_opt initializer_opt
      {
          ASTNode *decl = make_node("Declarator", $1, $2, $3);
          $$ = decl;
          free($1);
      }
    ;

initializer_opt
    : %empty                         { $$ = NULL; }
    | '=' assignment_expression     { $$ = make_node("Initializer", NULL, $2, NULL); }
    | '=' NEW type_spec '[' expression ']'
      { $$ = make_node("NewArray", NULL, $3, $5); }
    | '=' '{' argument_list_opt '}'  { $$ = make_node("ArrayInitializer", NULL, $3, NULL); }
    ;

compound_statement
    : '{' statement_list '}'         { $$ = make_node("Block", NULL, $2, NULL); }
    ;

statement_list
    : %empty                         { $$ = NULL; }
    | statement_list statement      { $$ = append_node($1, $2); }
    ;

/* Statements supported by the compiler's C/C++/Java subset. */
statement
    : compound_statement             { $$ = $1; }
    | declaration                    { $$ = $1; }
    | ';'                            { $$ = make_leaf("EmptyStatement", NULL); }
    | expression ';'                 { $$ = make_node("ExpressionStatement", NULL, $1, NULL); }
    | IF '(' expression ')' statement %prec IF_WITHOUT_ELSE
      { $$ = make_node("If", NULL, $3, $5); }
    | IF '(' expression ')' statement ELSE statement
      { $$ = make_node("IfElse", NULL, $3, make_node("Branches", NULL, $5, $7)); }
    | WHILE '(' expression ')' statement
      { $$ = make_node("While", NULL, $3, $5); }
    | FOR '(' for_initializer ';' optional_expression ';' optional_expression ')' statement
      {
          ASTNode *parts = make_node("ForParts", NULL, $3, $5);
          parts = make_node("ForParts", NULL, parts, $7);
          $$ = make_node("For", NULL, parts, $9);
      }
    | RETURN optional_expression ';' { $$ = make_node("Return", NULL, $2, NULL); }
    | BREAK ';'                      { $$ = make_leaf("Break", NULL); }
    | CONTINUE ';'                   { $$ = make_leaf("Continue", NULL); }
    | PRINTF '(' print_arguments_opt ')' ';'
      { $$ = make_node("Print", "printf", $3, NULL); }
    | SCANF '(' STRING_LITERAL ',' input_targets ')' ';'
      {
          ASTNode *format = make_node("Format", $3, $5, NULL);
          $$ = make_node("Input", "scanf", format, NULL);
          free($3);
      }
    | COUT SHL print_item print_stream_tail ';'
      { $$ = make_node("Print", "cout", append_node($3, $4), NULL); }
    | CIN SHR input_targets ';'
      { $$ = make_node("Input", "cin", $3, NULL); }
    /* I/O syntax used by the supported languages. */
    | SYSTEM '.' OUT '.' PRINT '(' print_arguments_opt ')' ';'
      { $$ = make_node("Print", "print", $7, NULL); }
    | SYSTEM '.' OUT '.' PRINTLN '(' print_arguments_opt ')' ';'
      { $$ = make_node("Print", "println", $7, NULL); }
    ;

for_initializer
    : %empty                         { $$ = NULL; }
  | type_spec declarator_list      { $$ = make_node("Declaration", NULL, $1, $2); }
    | expression                     { $$ = $1; }
    ;

optional_expression
    : %empty                         { $$ = NULL; }
    | expression                     { $$ = $1; }
    ;

print_arguments_opt
    : %empty                         { $$ = NULL; }
    | print_arguments                { $$ = $1; }
    ;

print_arguments
    : assignment_expression          { $$ = $1; }
    | print_arguments ',' assignment_expression { $$ = append_node($1, $3); }
    ;

print_stream_tail
    : %empty                         { $$ = NULL; }
    | print_stream_tail SHL print_item { $$ = append_node($1, $3); }
    ;

print_item
    : ENDL                           { $$ = make_leaf("PrintLine", NULL); }
    | assignment_expression          { $$ = $1; }
    ;

input_targets
    : input_target                   { $$ = $1; }
    | input_targets SHR input_target { $$ = append_node($1, $3); }
    | input_targets ',' input_target { $$ = append_node($1, $3); }
    ;

input_target
    : '&' IDENTIFIER                 { $$ = make_leaf("Identifier", $2); free($2); }
    | IDENTIFIER                     { $$ = make_leaf("Identifier", $1); free($1); }
    | IDENTIFIER '[' expression ']'  {
          ASTNode *array = make_leaf("Identifier", $1);
          $$ = make_node("ArrayAccess", NULL, array, $3);
          free($1);
      }
    ;

/* Expressions are split into precedence levels: OR is loosest, then AND,
 * comparisons, addition, multiplication, unary operators, then calls/indexes.
 * Separate rules make the language's operator precedence easy to follow. */
expression
    : assignment_expression         { $$ = $1; }
    ;

assignment_expression
    : logical_or_expression          { $$ = $1; }
    | postfix_expression '=' assignment_expression
      { $$ = make_node("Assignment", "=", $1, $3); }
    | postfix_expression ADD_ASSIGN assignment_expression
      { $$ = make_node("Assignment", "+=", $1, $3); }
    | postfix_expression SUB_ASSIGN assignment_expression
      { $$ = make_node("Assignment", "-=", $1, $3); }
    | postfix_expression MUL_ASSIGN assignment_expression
      { $$ = make_node("Assignment", "*=", $1, $3); }
    | postfix_expression DIV_ASSIGN assignment_expression
      { $$ = make_node("Assignment", "/=", $1, $3); }
    | postfix_expression MOD_ASSIGN assignment_expression
      { $$ = make_node("Assignment", "%=", $1, $3); }
    ;

logical_or_expression
    : logical_and_expression         { $$ = $1; }
    | logical_or_expression OR_OR logical_and_expression
      { $$ = make_node("Binary", "||", $1, $3); }
    ;

logical_and_expression
    : equality_expression            { $$ = $1; }
    | logical_and_expression AND_AND equality_expression
      { $$ = make_node("Binary", "&&", $1, $3); }
    ;

equality_expression
    : relational_expression          { $$ = $1; }
    | equality_expression EQ relational_expression
      { $$ = make_node("Binary", "==", $1, $3); }
    | equality_expression NE relational_expression
      { $$ = make_node("Binary", "!=", $1, $3); }
    ;

relational_expression
    : additive_expression            { $$ = $1; }
    | relational_expression '<' additive_expression { $$ = make_node("Binary", "<", $1, $3); }
    | relational_expression LE additive_expression  { $$ = make_node("Binary", "<=", $1, $3); }
    | relational_expression '>' additive_expression { $$ = make_node("Binary", ">", $1, $3); }
    | relational_expression GE additive_expression  { $$ = make_node("Binary", ">=", $1, $3); }
    ;

additive_expression
    : multiplicative_expression      { $$ = $1; }
    | additive_expression '+' multiplicative_expression { $$ = make_node("Binary", "+", $1, $3); }
    | additive_expression '-' multiplicative_expression { $$ = make_node("Binary", "-", $1, $3); }
    ;

multiplicative_expression
    : unary_expression               { $$ = $1; }
    | multiplicative_expression '*' unary_expression { $$ = make_node("Binary", "*", $1, $3); }
    | multiplicative_expression '/' unary_expression { $$ = make_node("Binary", "/", $1, $3); }
    | multiplicative_expression '%' unary_expression { $$ = make_node("Binary", "%", $1, $3); }
    ;

unary_expression
    : postfix_expression             { $$ = $1; }
    | '!' unary_expression           { $$ = make_node("Unary", "!", $2, NULL); }
    | '-' unary_expression           { $$ = make_node("Unary", "-", $2, NULL); }
    | '+' unary_expression           { $$ = make_node("Unary", "+", $2, NULL); }
    | '~' unary_expression           { $$ = make_node("Unary", "~", $2, NULL); }
    | INC IDENTIFIER                 { $$ = make_node("Update", "++prefix", make_leaf("Identifier", $2), NULL); free($2); }
    | DEC IDENTIFIER                 { $$ = make_node("Update", "--prefix", make_leaf("Identifier", $2), NULL); free($2); }
    ;

postfix_expression
    : primary_expression             { $$ = $1; }
    | postfix_expression '(' argument_list_opt ')'
      { $$ = make_node("Call", NULL, $1, $3); }
    | postfix_expression '[' expression ']'
      { $$ = make_node("ArrayAccess", NULL, $1, $3); }
    | postfix_expression '.' IDENTIFIER
      { $$ = make_node("MemberAccess", $3, $1, NULL); free($3); }
    | postfix_expression INC         { $$ = make_node("Update", "post++", $1, NULL); }
    | postfix_expression DEC         { $$ = make_node("Update", "post--", $1, NULL); }
    ;

primary_expression
    : IDENTIFIER                     { $$ = make_leaf("Identifier", $1); free($1); }
    | NUMBER                         { $$ = make_leaf("Number", $1); free($1); }
    | STRING_LITERAL                 { $$ = make_leaf("String", $1); free($1); }
    | CHAR_LITERAL                   { $$ = make_leaf("Character", $1); free($1); }
    | TRUE                           { $$ = make_leaf("Boolean", "true"); }
    | FALSE                          { $$ = make_leaf("Boolean", "false"); }
    | '(' expression ')'             { $$ = $2; }
    ;

argument_list_opt
    : %empty                         { $$ = NULL; }
    | argument_list                  { $$ = $1; }
    ;

argument_list
    : assignment_expression          { $$ = $1; }
    | argument_list ',' assignment_expression { $$ = append_node($1, $3); }
    ;

%%

int main(void) {
    int status = yyparse();
    if (status == 0 && parser_root) {
        puts("Syntax analysis successful. AST:");
        print_ast(parser_root, 0);
        ast_destroy(parser_root);
        parser_root = NULL;
    }
    return status;
}

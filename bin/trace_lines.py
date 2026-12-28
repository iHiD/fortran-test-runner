#!/usr/bin/env python3

# Synopsis:
# Write a traced copy of a Fortran program, which sends each line as it starts and the variables each line sets.

# Usage:
# trace_lines.py <main.f90>

# Output:
# The traced copy on stdout, or an exit code of 1 if tree-sitter can't parse the file.
#
# Every call goes on the line of the statement it belongs to, joined with `;`, so every line keeps its number.
# A statement that starts a line gets `call worlds_line(<line>);` in front of it.
# An assignment, a read, an allocate or a subroutine call gets `; call worlds_set("<name>", <name>)` after it,
# for each variable it may have set. The tracer sends the value if it changed.
# A procedure's first statement also gets `call worlds_begin(<line>)` and its arguments, so they are sent
# on the line that names the procedure.
# A counted `do` loop sends its line again before `end do`, and its variable at the start of each pass.
# A `do while` and an `else if` send their line from inside the condition, through `worlds_at(<line>)`.
# Nothing goes inside a pure or elemental procedure, a `do concurrent`, a `forall` or a `where`,
# or before a statement that has a label.

import sys

import tree_sitter
import tree_sitter_fortran

PARSER = tree_sitter.Parser(tree_sitter.Language(tree_sitter_fortran.language()))

# The statements that a call can go in front of.
EXECUTABLE = {
    "assignment_statement",
    "pointer_association_statement",
    "subroutine_call",
    "print_statement",
    "write_statement",
    "read_statement",
    "open_statement",
    "close_statement",
    "inquire_statement",
    "file_position_statement",
    "if_statement",
    "do_loop",
    "select_case_statement",
    "select_type_statement",
    "select_rank_statement",
    "allocate_statement",
    "deallocate_statement",
    "nullify_statement",
    "keyword_statement",
    "stop_statement",
    "block_construct",
    "associate_statement",
    "where_statement",
    "where_construct",
    "forall_statement",
    "forall_construct",
}

PROCEDURES = {"function", "subroutine", "module_procedure"}


class Variable:
    def __init__(self, name, guard=None, intent=None):
        self.name = name
        self.guard = guard
        self.intent = intent

    def set_call(self):
        call = f'call worlds_set("{self.name}", {self.name})'
        return f"if ({self.guard}({self.name})) {call}" if self.guard else call


class Rewriter:
    def __init__(self, source):
        self.source = source
        self.insertions = []
        self.lines_with_call = set()

    def text(self, node):
        return self.source[node.start_byte:node.end_byte].decode("utf-8", "replace")

    def insert(self, offset, text):
        self.insertions.append((offset, len(self.insertions), text))

    def output(self):
        result = self.source
        for offset, _, text in sorted(self.insertions, reverse=True):
            result = result[:offset] + text.encode() + result[offset:]
        return result

    # The end of a statement's own text, before any newline or comment that tree-sitter counts in it.
    def statement_end(self, node):
        end = node.start_byte
        for child in node.children:
            if child.type != "comment" and self.source[child.start_byte:child.end_byte].strip():
                end = max(end, child.end_byte)
        return end if node.children else node.end_byte

    # Declarations

    def declared_variables(self, scope_node):
        variables = {}
        for child in scope_node.named_children:
            if child.type == "variable_declaration":
                for variable in self.declaration_variables(child):
                    variables[variable.name.lower()] = variable
        return variables

    def declaration_variables(self, declaration):
        named = declaration.named_children
        if not named or named[0].type != "intrinsic_type" or self.text(named[0]).lower().startswith("complex"):
            return []
        guard = None
        intent = None
        optional = False
        for child in named:
            if child.type != "type_qualifier":
                continue
            qualifier = self.text(child).lower().replace(" ", "")
            if qualifier in ("parameter", "external", "intrinsic") or "*" in qualifier:
                return []
            if qualifier == "allocatable":
                guard = "allocated" if guard is None else "both"
            elif qualifier == "pointer":
                guard = "associated" if guard is None else "both"
            elif qualifier == "optional":
                optional = True
            elif qualifier.startswith("intent("):
                intent = qualifier[len("intent("):-1]
        if optional:
            guard = "present" if guard is None else "both"
        if guard == "both":
            return []

        variables = []
        for child in named[1:]:
            if child.type == "identifier":
                name = child
            elif child.type in ("sized_declarator", "init_declarator", "pointer_init_declarator"):
                if child.type == "sized_declarator" and "*" in self.text(child):
                    continue
                sized = next((c for c in child.named_children if c.type == "sized_declarator"), None)
                if sized is not None and "*" in self.text(sized):
                    continue
                name = self.first_identifier(child)
            else:
                continue
            if name is not None:
                variables.append(Variable(self.text(name), guard, intent))
        return variables

    def first_identifier(self, node):
        if node.type == "identifier":
            return node
        for child in node.named_children:
            found = self.first_identifier(child)
            if found is not None:
                return found
        return None

    # The variable that a target such as `x`, `xs(i)` or `name(1:2)` sets.
    def target_variable(self, node, scope):
        if node is None:
            return None
        if node.type == "call_expression" and node.named_children:
            node = node.named_children[0]
        if node.type == "identifier":
            return scope.get(self.text(node).lower())
        return None

    # Program units

    def rewrite(self, root):
        for unit in root.named_children:
            if unit.type == "program":
                self.use_trace(unit, "program_statement")
                self.trace_unit(unit, {})
            elif unit.type == "module":
                self.use_trace(unit, "module_statement")
                module_variables = self.declared_variables(unit)
                for procedures in unit.named_children:
                    if procedures.type == "internal_procedures":
                        self.trace_procedures(procedures, module_variables)
            elif unit.type in PROCEDURES:
                self.use_trace(unit, unit.type + "_statement")
                self.trace_procedure(unit, {})

    def use_trace(self, unit, statement_type):
        statement = next((c for c in unit.named_children if c.type == statement_type), None)
        if statement is not None:
            self.insert(self.statement_end(statement), "; use worlds_trace")

    def trace_unit(self, unit, host_variables, entry=None):
        variables = dict(host_variables)
        variables.update(self.declared_variables(unit))
        self.trace_body(unit.named_children, variables, entry)
        for procedures in unit.named_children:
            if procedures.type == "internal_procedures":
                self.trace_procedures(procedures, variables)

    def trace_procedures(self, procedures, host_variables):
        for procedure in procedures.named_children:
            if procedure.type in PROCEDURES:
                self.trace_procedure(procedure, host_variables)

    def trace_procedure(self, procedure, host_variables):
        statement = procedure.named_children[0] if procedure.named_children else None
        if statement is None or not statement.type.endswith("_statement"):
            return
        qualifiers = {self.text(c).lower() for c in statement.named_children if c.type == "procedure_qualifier"}
        if ("pure" in qualifiers or "elemental" in qualifiers) and "impure" not in qualifiers:
            return

        variables = dict(host_variables)
        own = self.declared_variables(procedure)
        # A function with no result clause sets a variable with its own name.
        name = next((c for c in statement.named_children if c.type == "name"), None)
        typed = any(c.type == "intrinsic_type" for c in statement.named_children)
        has_result = any(c.type == "function_result" for c in statement.named_children)
        if procedure.type == "function" and name is not None and typed and not has_result:
            own.setdefault(self.text(name).lower(), Variable(self.text(name)))
        variables.update(own)

        parameters = next((c for c in statement.named_children if c.type == "parameters"), None)
        arguments = []
        if parameters is not None:
            for parameter in parameters.named_children:
                variable = own.get(self.text(parameter).lower())
                if variable is not None and variable.intent != "out":
                    arguments.append(variable)
        entry = [f"call worlds_begin({statement.start_point[0] + 1})"] + [a.set_call() for a in arguments]

        self.trace_body(procedure.named_children, variables, entry)
        for procedures in procedure.named_children:
            if procedures.type == "internal_procedures":
                self.trace_procedures(procedures, variables)

    # Statements

    # Traces a list of statements. variables is None inside a block, where a name may mean another variable.
    # entry holds the calls for the first statement of a procedure, and is used up by it.
    def trace_body(self, statements, variables, entry=None, first_calls=None):
        entry = list(entry) if entry else []
        first_calls = list(first_calls) if first_calls else []
        previous = None
        for statement in statements:
            labelled = (
                previous is not None
                and previous.type == "statement_label"
                and previous.start_point[0] == statement.start_point[0]
            )
            previous = statement
            if statement.type not in EXECUTABLE or labelled:
                continue

            line = statement.start_point[0] + 1
            calls = entry + first_calls
            entry, first_calls = [], []
            # A `do while` sends its line from its condition, each time it checks it.
            if line not in self.lines_with_call and not self.is_while_loop(statement):
                calls.append(f"call worlds_line({line})")
            self.lines_with_call.add(line)
            if calls:
                self.insert(statement.start_byte, "; ".join(calls) + "; ")

            sets = self.set_calls(statement, variables) if variables is not None else []
            if sets:
                self.insert(self.statement_end(statement), "; " + "; ".join(sets))
            self.trace_inside(statement, variables)

    def set_calls(self, statement, variables):
        targets = []
        named = statement.named_children
        if statement.type == "assignment_statement" and named:
            targets = [named[0]]
        elif statement.type == "subroutine_call":
            arguments = next((c for c in named if c.type == "argument_list"), None)
            targets = arguments.named_children if arguments is not None else []
            targets = [t.named_children[-1] if t.type == "keyword_argument" else t for t in targets]
        elif statement.type == "read_statement":
            items = next((c for c in named if c.type == "input_item_list"), None)
            targets = items.named_children if items is not None else []
        elif statement.type == "allocate_statement":
            targets = [c for c in named if c.type in ("call_expression", "identifier", "sized_allocation")]
            targets = [self.first_identifier(t) for t in targets]
        elif statement.type == "if_statement" and not self.is_block_if(statement):
            action = named[-1] if named else None
            if action is not None and action.type in ("assignment_statement", "subroutine_call", "read_statement"):
                return self.set_calls(action, variables)

        calls = []
        for target in targets:
            variable = self.target_variable(target, variables)
            if variable is not None:
                call = variable.set_call()
                if call not in calls:
                    calls.append(call)
        return calls

    def is_while_loop(self, statement):
        do = statement.named_children[0] if statement.type == "do_loop" and statement.named_children else None
        return do is not None and any(c.type == "while_statement" for c in do.named_children)

    def is_block_if(self, statement):
        return any(c.type == "end_if_statement" for c in statement.named_children)

    def trace_inside(self, statement, variables):
        if statement.type == "if_statement" and self.is_block_if(statement):
            for child in statement.named_children:
                if child.type == "elseif_clause":
                    condition = next((c for c in child.named_children if c.type == "parenthesized_expression"), None)
                    if condition is not None:
                        self.around_condition(condition, child.start_point[0] + 1)
                    self.trace_body(child.named_children, variables)
                elif child.type == "else_clause":
                    self.trace_body(child.named_children, variables)
            self.trace_body(statement.named_children, variables)
        elif statement.type in ("select_case_statement", "select_type_statement", "select_rank_statement"):
            for child in statement.named_children:
                if child.type in ("case_statement", "type_statement", "rank_statement"):
                    inner = variables if statement.type == "select_case_statement" else None
                    self.trace_body(child.named_children, inner)
        elif statement.type == "do_loop":
            self.trace_loop(statement, variables)
        elif statement.type in ("block_construct", "associate_statement"):
            self.trace_body(statement.named_children, None)

    def around_condition(self, condition, line):
        self.insert(condition.start_byte + 1, f"worlds_at({line}) .and. (")
        self.insert(condition.end_byte - 1, ")")

    def trace_loop(self, loop, variables):
        named = loop.named_children
        do = next((c for c in named if c.type == "do_statement"), None)
        end = next((c for c in named if c.type == "end_do_loop_statement"), None)
        if do is None or end is None:
            return
        control = do.named_children
        if any(c.type == "concurrent_statement" for c in control):
            return
        # An old-style `do 10 i = 1, 3` ends at a labelled statement.
        if any(c.type == "statement_label_reference" for c in control):
            return
        line = loop.start_point[0] + 1

        loop_control = next((c for c in control if c.type == "loop_control_expression"), None)
        while_statement = next((c for c in control if c.type == "while_statement"), None)
        first_calls = []
        counter = None
        if loop_control is not None and variables is not None:
            counter = self.target_variable(self.first_identifier(loop_control), variables)
            if counter is not None:
                first_calls.append(counter.set_call())

        body = [c for c in named if c is not do and c is not end]
        self.trace_body(body, variables, first_calls=first_calls)

        if while_statement is not None:
            condition = next((c for c in while_statement.named_children if c.type == "parenthesized_expression"), None)
            if condition is not None:
                self.around_condition(condition, line)
        else:
            self.insert(end.start_byte, f"call worlds_line({line}); ")
            if counter is not None:
                self.insert(self.statement_end(end), "; " + counter.set_call())


def main():
    with open(sys.argv[1], "rb") as file:
        source = file.read()
    tree = PARSER.parse(source)
    if tree.root_node.has_error:
        sys.exit(1)
    rewriter = Rewriter(source)
    rewriter.rewrite(tree.root_node)
    sys.stdout.buffer.write(rewriter.output())


if __name__ == "__main__":
    main()

import highsd;
import std.stdio : writeln;

void main() @safe
{
    auto lp = LinearProgram(
        cost: [1, 1], offset: 3,
        colLower: [0, 1], colUpper: [4, double.infinity],
        rowLower: [-double.infinity, 5, 6], rowUpper: [7, 15, double.infinity],
        matrix: csc([0, 2, 5], [1, 2, 0, 1, 2], [1, 3, 1, 2, 2])
    );
    auto result = solve(lp);
    if (result.modelStatus == ModelStatus.optimal && result.hasPrimal)
        writeln(result.objective, " at ", result.colValue);
    else
        writeln(result.modelStatus);
}

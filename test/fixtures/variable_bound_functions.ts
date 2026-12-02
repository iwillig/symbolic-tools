function helper(a: number): number { return a + 1; }
export function declaredFn(a: number): number { return helper(a); }
export const arrowFn = (a: number): number => { return helper(a); };
export const asyncArrowFn = async (a: number): Promise<number> => { return helper(a); };

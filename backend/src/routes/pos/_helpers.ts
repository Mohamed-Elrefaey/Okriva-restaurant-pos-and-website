/**
 * Re-exported from ../_helpers so POS route files keep their existing import
 * path. The implementation now lives in one place alongside the other branch
 * resolvers.
 */
export {
  resolveBranchIdForRequest,
  resolveBranchId,
  resolveBranchIdFromHeader,
  defaultBranchId,
} from '../_helpers';

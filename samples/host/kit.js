// @ts-check
/**
 * The host kit's call tokens. An app installs `@essiarab/enigmals-host` and requires
 * `@essiarab/enigmals-host/calls/tokens`; inside this repository the sample takes the same file
 * from the service's folder, where the package is made from.
 */
let tokens;
try {
  tokens = require('@essiarab/enigmals-host/calls/tokens');
} catch {
  tokens = require('../../service/calls/src/auth/tokens');
}

module.exports = { signCallToken: tokens.signCallToken, verifyHostToken: tokens.verifyHostToken, signAdminToken: tokens.signAdminToken };

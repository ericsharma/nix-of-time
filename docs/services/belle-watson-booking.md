# Belle Watson Studio booking

Students book and pay for ballet sessions at `book.bellewatsonstudio.com`. Runs on trigkey, port 4222 (loopback), database `bellebooking`. Module: `hosts/nixos/optional/belle-watson-booking.nix`. The code, the payment rules and the Stripe setup steps are in `booking/README.md` of the `Belle-Watson-Studios` repo.

## Make an admin

The person signs up on the site first. Then on trigkey:

```sh
sudo belle-watson-booking-admin <email>
```

## Turn on payments or mail

The settings are lines in the sops secret `belle-watson-booking/env`. Payments need both Stripe lines, mail needs both mail lines.

```
STRIPE_SECRET_KEY=rk_live_...
STRIPE_WEBHOOK_SECRET=whsec_...
SMTP_URL=smtps://user:password@host
MAIL_FROM=Belle Watson Studio <hello@bellewatsonstudio.com>
TEACHER_EMAIL=...
```

After `deploy` the service restarts by itself. Its first log line says what is on:

```sh
journalctl -u belle-watson-booking -n 20
```

When mail goes on, new accounts must confirm their email. An older account that was never confirmed gets a mail at its next sign-in.

## Deploy a new version

1. Push to `main` of `Belle-Watson-Studios`.
2. `nix flake update belle-watson-studios`
3. If `booking/pnpm-lock.yaml` changed, the build prints a new hash. Put it in the module.
4. `deploy`. Migrations run at the start of the service.

## Fix

- **A card did not work:** the Studio page shows it. The student saves another card in the account page, and it is charged at once.
- **A charge or refund does not finish:** the service tries again each minute and logs the reason (`journalctl -u belle-watson-booking | grep -E "charge|refund"`). A repeated try cannot charge twice.
- **A member paid and has no sessions:** in Stripe, open the webhook endpoint and send the failed event again. An event that arrives twice counts once.
- **A student cannot sign in:** Studio → Students → the student → Make a password link.

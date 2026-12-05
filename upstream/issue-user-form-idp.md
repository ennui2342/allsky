<!-- POSTED 2026-11-20 as https://github.com/aaronwmorris/indi-allsky/issues/3350. Title: -->
<!-- User page: saving name/password always fails with a silent 400 (IDP "Not a valid choice") -->

On the User page, saving does nothing: no success message and no error. So the password (and name) can't be changed from the web UI. The browser gets `400` from `POST /indi-allsky/ajax/user` every time.

### Cause

`IndiAllskyUserInfoForm` has a read-only `IDP` `SelectField` ([forms.py](https://github.com/aaronwmorris/indi-allsky/blob/main/indi_allsky/flask/forms.py#L9044)), added with the OIDC support. `user.html` doesn't render or send `IDP`, so it's `None` when the form is built from `request.json`. WTForms' choice check then fails:

```
{'IDP': ['Not a valid choice.']}
```

`user.html` shows errors only for keys in its `fields` list and skips `form_global` ([user.html#L415](https://github.com/aaronwmorris/indi-allsky/blob/main/indi_allsky/flask/templates/user.html#L415)). So neither the `IDP` error nor "Please fix the errors above" appears, and the page looks like it did nothing.

### Reproduce

Log in as a local user, open User, enter the current password and a new one twice, and save. Or call the form directly with what the page sends:

```python
data = {"USERNAME": "u", "NAME": "Name", "EMAIL": "x@y.z", "ADMIN": True,
        "CURRENT_PASSWORD": "oldpassword1",
        "NEW_PASSWORD": "newpassword1", "NEW_PASSWORD2": "newpassword1"}
form = IndiAllskyUserInfoForm(data=data)
form.validate(user)   # False, {'IDP': ['Not a valid choice.']}
```

The same data with `"IDP": "local"` added validates.

### Possible fix

`IDP` is display-only (`AjaxUserInfoView.post()` never reads it), so it shouldn't be validated:

```python
IDP = SelectField('Identity Provider', choices=IDP_choices, validate_choice=False, validators=[], render_kw={'readonly' : True, 'disabled' : 'disabled'})
```

I tested that with the same data: it validates, and a mismatched `NEW_PASSWORD2` is still rejected with "Passwords do not match". Separately, showing `form_global` in `user.html`'s error handler would stop the next field-level error like this from failing silently.

Workaround for anyone else hitting this: `./misc/usertool.py resetpass -u <username>`.

Seen on a Pi 4 (Ubuntu 24.04, WTForms 3.2.2, Flask-WTF 1.3.0). The same code is on current `main` (f13e6a1).

### AI disclosure

I diagnosed this and wrote this issue with Claude (Anthropic's AI assistant), on my own setup. I've reviewed it, and the reproduction above was run on my unit.

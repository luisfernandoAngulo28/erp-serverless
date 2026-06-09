import json
from decimal import Decimal


def to_json_safe(value):
    """Convierte Decimal de DynamoDB a int/float para que json.dumps no falle."""
    if isinstance(value, list):
        return [to_json_safe(v) for v in value]
    if isinstance(value, dict):
        return {k: to_json_safe(v) for k, v in value.items()}
    if isinstance(value, Decimal):
        return int(value) if value % 1 == 0 else float(value)
    return value


def scan_all(table, **kwargs):
    """Recorre todas las páginas de un DynamoDB Scan usando LastEvaluatedKey.
    Devuelve la lista completa de items sin el límite de 200/100 por página."""
    items = []
    kwargs.pop('Limit', None)  # ignorar cualquier Limit heredado
    while True:
        result = table.scan(**kwargs)
        items.extend(result.get('Items', []))
        last_key = result.get('LastEvaluatedKey')
        if not last_key:
            break
        kwargs['ExclusiveStartKey'] = last_key
    return items


def build_response(status_code, body):
    return {
        'statusCode': status_code,
        'headers': {
            'Content-Type': 'application/json',
            'Access-Control-Allow-Origin': '*',
            'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
            'Access-Control-Allow-Headers': 'Content-Type, Authorization, x-api-role, x-tenant-id',
            'X-Content-Type-Options': 'nosniff'
        },
        'body': json.dumps(body)
    }


def error_response(status_code, message, details=None):
    error_payload = {
        'ok': False,
        'error': {
            'status': status_code,
            'message': message
        }
    }
    if details is not None:
        error_payload['error']['details'] = details
    return build_response(status_code, error_payload)


def parse_json_body(raw_body):
    if not raw_body:
        return {}
    try:
        return json.loads(raw_body)
    except json.JSONDecodeError as exc:
        raise ValueError('JSON invalido en el body') from exc


def resolve_table_name(raw_name, default_name):
    """
    In local SAM, env vars sourced from !Ref can arrive as logical IDs
    (e.g. ProductosTable) instead of explicit physical names.
    """
    if not raw_name:
        return default_name

    value = str(raw_name).strip()
    logical_like = value.endswith('Table') and value.lower() != default_name.lower()
    if logical_like:
        return default_name

    return value

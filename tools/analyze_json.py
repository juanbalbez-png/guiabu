import json
import sys
sys.stdout.reconfigure(encoding='utf-8')

with open(r'C:\Users\Juan\Downloads\next\cochabamba_routes.json', 'r', encoding='utf-8') as f:
    data = json.load(f)

print(f'Total routes in JSON: {len(data)}')
print()
print(f'{"short_name":>12} | {"shapes":>6} | {"route_long_name"}')
print('-' * 100)
for r in data:
    name = r.get('route_short_name', '?')
    shapes = len(r.get('shapes', []))
    long_name = r.get('route_long_name', '')[:80]
    coords_per_shape = [len(s.get('coordinates', [])) for s in r.get('shapes', [])]
    print(f'{name:>12} | {shapes:>6} | {long_name} | coords: {coords_per_shape}')
